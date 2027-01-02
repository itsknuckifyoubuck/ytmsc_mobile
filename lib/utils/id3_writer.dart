import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class Id3TagData {
  final Map<String, String> textFrames;
  final Uint8List? coverBytes;

  const Id3TagData({
    required this.textFrames,
    this.coverBytes,
  });
}

class Id3Writer {
  /// Writes a clean ID3v2.3 header (UTF-16LE + optional JPG APIC cover) to the start of an MP3 file.
  static Future<void> writeTags({
    required File mp3File,
    required String title,
    required List<String> artists,
    required List<String> albumArtists,
    required String album,
    required String track,
    required String disc,
    Uint8List? coverJpgBytes,
  }) async {
    final originalBytes = await mp3File.readAsBytes();
    final audioPayload = _stripExistingId3v2(originalBytes);

    final framesBuilder = BytesBuilder(copy: false);

    // ID3v2.3 joins multiple artists with '/'
    final joinedArtists = artists.join('/');
    final joinedAlbumArtists = albumArtists.join('/');

    framesBuilder.add(_buildTextFrame('TIT2', title));
    framesBuilder.add(_buildTextFrame('TPE1', joinedArtists));
    framesBuilder.add(_buildTextFrame('TPE2', joinedAlbumArtists));
    framesBuilder.add(_buildTextFrame('TALB', album));
    framesBuilder.add(_buildTextFrame('TRCK', track));
    framesBuilder.add(_buildTextFrame('TPOS', disc));

    if (coverJpgBytes != null && coverJpgBytes.isNotEmpty) {
      framesBuilder.add(_buildApicFrame(coverJpgBytes));
    }

    final framesBytes = framesBuilder.toBytes();
    final header = _buildId3v23Header(framesBytes.length);

    final outBuilder = BytesBuilder(copy: false)
      ..add(header)
      ..add(framesBytes)
      ..add(audioPayload);

    await mp3File.writeAsBytes(outBuilder.toBytes(), flush: true);
  }

  /// Reads existing ID3v2.3 text frames and APIC cover art from an MP3 file.
  static Future<Id3TagData> readTags(File mp3File) async {
    final bytes = await mp3File.readAsBytes();
    final parsed = _parseFrames(bytes);
    final textFrames = <String, String>{};
    Uint8List? coverBytes;

    for (final frame in parsed.frames) {
      if (frame.id.startsWith('T') && frame.id != 'TXXX') {
        textFrames[frame.id] = _decodeTextFrame(frame.data);
      } else if (frame.id == 'APIC' && coverBytes == null) {
        coverBytes = _extractApicImage(frame.data);
      }
    }

    return Id3TagData(textFrames: textFrames, coverBytes: coverBytes);
  }

  /// Updates ONLY existing ID3v2.3 text frames in place (without adding new text frames)
  /// and optionally replaces the APIC cover art while preserving all other frames and audio.
  static Future<void> updateTagsInPlace({
    required File mp3File,
    required Map<String, String> updatedTextFrames,
    Uint8List? newCoverJpgBytes,
    bool removeCover = false,
  }) async {
    final originalBytes = await mp3File.readAsBytes();
    final parsed = _parseFrames(originalBytes);
    final audioPayload = _stripExistingId3v2(originalBytes);

    final framesBuilder = BytesBuilder(copy: false);
    var apicWritten = false;

    for (final frame in parsed.frames) {
      if (frame.id.startsWith('T') &&
          frame.id != 'TXXX' &&
          updatedTextFrames.containsKey(frame.id)) {
        framesBuilder.add(
          _buildTextFrame(frame.id, updatedTextFrames[frame.id]!),
        );
      } else if (frame.id == 'APIC') {
        if (removeCover) {
          continue;
        }
        if (newCoverJpgBytes != null && newCoverJpgBytes.isNotEmpty) {
          if (!apicWritten) {
            framesBuilder.add(_buildApicFrame(newCoverJpgBytes));
            apicWritten = true;
          }
        } else {
          framesBuilder.add(_buildRawFrame(frame.id, frame.flags, frame.data));
          apicWritten = true;
        }
      } else {
        framesBuilder.add(_buildRawFrame(frame.id, frame.flags, frame.data));
      }
    }

    if (!removeCover &&
        !apicWritten &&
        newCoverJpgBytes != null &&
        newCoverJpgBytes.isNotEmpty) {
      framesBuilder.add(_buildApicFrame(newCoverJpgBytes));
    }

    final framesBytes = framesBuilder.toBytes();
    final header = _buildId3v23Header(framesBytes.length);

    final outBuilder = BytesBuilder(copy: false)
      ..add(header)
      ..add(framesBytes)
      ..add(audioPayload);

    await mp3File.writeAsBytes(outBuilder.toBytes(), flush: true);
  }

  static _ParsedId3 _parseFrames(Uint8List bytes) {
    if (bytes.length < 10 ||
        bytes[0] != 0x49 ||
        bytes[1] != 0x44 ||
        bytes[2] != 0x33) {
      return const _ParsedId3([]);
    }

    final versionMajor = bytes[3];
    final flags = bytes[5];
    final hasExtHeader = (flags & 0x40) != 0;
    final tagSize = ((bytes[6] & 0x7F) << 21) |
        ((bytes[7] & 0x7F) << 14) |
        ((bytes[8] & 0x7F) << 7) |
        (bytes[9] & 0x7F);
    final endOffset = (10 + tagSize).clamp(10, bytes.length);

    var pos = 10;
    if (hasExtHeader && pos + 4 <= endOffset) {
      final extSize = versionMajor == 4
          ? (((bytes[pos] & 0x7F) << 21) |
              ((bytes[pos + 1] & 0x7F) << 14) |
              ((bytes[pos + 2] & 0x7F) << 7) |
              (bytes[pos + 3] & 0x7F))
          : ((bytes[pos] << 24) |
              (bytes[pos + 1] << 16) |
              (bytes[pos + 2] << 8) |
              bytes[pos + 3]);
      pos += versionMajor == 4 ? extSize : (4 + extSize);
    }

    final frames = <_RawId3Frame>[];
    while (pos + 10 <= endOffset) {
      if (bytes[pos] == 0x00) break; // Padding
      final id = String.fromCharCodes(bytes.sublist(pos, pos + 4));
      final size = versionMajor == 4
          ? (((bytes[pos + 4] & 0x7F) << 21) |
              ((bytes[pos + 5] & 0x7F) << 14) |
              ((bytes[pos + 6] & 0x7F) << 7) |
              (bytes[pos + 7] & 0x7F))
          : ((bytes[pos + 4] << 24) |
              (bytes[pos + 5] << 16) |
              (bytes[pos + 6] << 8) |
              bytes[pos + 7]);
      final frameFlags = Uint8List.fromList([bytes[pos + 8], bytes[pos + 9]]);
      pos += 10;
      if (size <= 0 || pos + size > endOffset) break;
      final data = Uint8List.sublistView(bytes, pos, pos + size);
      frames.add(_RawId3Frame(id: id, flags: frameFlags, data: data));
      pos += size;
    }

    return _ParsedId3(frames);
  }

  static String _decodeTextFrame(Uint8List data) {
    if (data.isEmpty) return '';
    final encoding = data[0];
    final content = Uint8List.sublistView(data, 1);
    if (content.isEmpty) return '';

    if (encoding == 0x00) {
      return latin1.decode(content, allowInvalid: true).replaceAll('\x00', '');
    } else if (encoding == 0x03) {
      return utf8.decode(content, allowMalformed: true).replaceAll('\x00', '');
    } else if (encoding == 0x01 || encoding == 0x02) {
      var littleEndian = encoding == 0x01;
      var start = 0;
      if (content.length >= 2) {
        if (content[0] == 0xFF && content[1] == 0xFE) {
          littleEndian = true;
          start = 2;
        } else if (content[0] == 0xFE && content[1] == 0xFF) {
          littleEndian = false;
          start = 2;
        }
      }
      final units = <int>[];
      for (var i = start; i + 1 < content.length; i += 2) {
        final code = littleEndian
            ? (content[i] | (content[i + 1] << 8))
            : ((content[i] << 8) | content[i + 1]);
        if (code == 0) break;
        units.add(code);
      }
      return String.fromCharCodes(units);
    }
    return utf8.decode(content, allowMalformed: true).replaceAll('\x00', '');
  }

  static Uint8List? _extractApicImage(Uint8List data) {
    if (data.length < 4) return null;
    final encoding = data[0];
    var pos = 1;
    // Skip null-terminated MIME type
    while (pos < data.length && data[pos] != 0x00) {
      pos++;
    }
    pos++; // skip null
    if (pos >= data.length) return null;
    pos++; // skip picture type byte

    // Skip null-terminated description
    if (encoding == 0x01 || encoding == 0x02) {
      while (pos + 1 < data.length &&
          !(data[pos] == 0x00 && data[pos + 1] == 0x00)) {
        pos += 2;
      }
      pos += 2;
    } else {
      while (pos < data.length && data[pos] != 0x00) {
        pos++;
      }
      pos++;
    }
    if (pos >= data.length) return null;
    return Uint8List.sublistView(data, pos);
  }

  static Uint8List _buildRawFrame(String id, Uint8List flags, Uint8List data) {
    final frame = BytesBuilder(copy: false)
      ..add(ascii.encode(id))
      ..add(_uint32BigEndian(data.length))
      ..add(flags)
      ..add(data);
    return frame.toBytes();
  }

  static Uint8List _stripExistingId3v2(Uint8List bytes) {
    if (bytes.length < 10) return bytes;
    if (bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33) {
      final flags = bytes[5];
      final hasFooter = (flags & 0x10) != 0;
      final tagSize = ((bytes[6] & 0x7F) << 21) |
          ((bytes[7] & 0x7F) << 14) |
          ((bytes[8] & 0x7F) << 7) |
          (bytes[9] & 0x7F);
      final offset = 10 + tagSize + (hasFooter ? 10 : 0);
      if (offset < bytes.length) {
        return Uint8List.sublistView(bytes, offset);
      }
    }
    return bytes;
  }

  static Uint8List _buildId3v23Header(int payloadSize) {
    final header = Uint8List(10);
    header[0] = 0x49; // 'I'
    header[1] = 0x44; // 'D'
    header[2] = 0x33; // '3'
    header[3] = 0x03; // Version 2.3
    header[4] = 0x00; // Revision 0
    header[5] = 0x00; // Flags
    header[6] = (payloadSize >> 21) & 0x7F;
    header[7] = (payloadSize >> 14) & 0x7F;
    header[8] = (payloadSize >> 7) & 0x7F;
    header[9] = payloadSize & 0x7F;
    return header;
  }

  static Uint8List _buildTextFrame(String frameId, String value) {
    final payload = BytesBuilder(copy: false)
      ..addByte(0x01) // UTF-16 with BOM (standard for ID3v2.3)
      ..add(_encodeUtf16LeWithBom(value));

    final data = payload.toBytes();
    final frame = BytesBuilder(copy: false)
      ..add(ascii.encode(frameId))
      ..add(_uint32BigEndian(data.length))
      ..add(const [0x00, 0x00]) // Frame flags
      ..add(data);

    return frame.toBytes();
  }

  static Uint8List _buildApicFrame(Uint8List imageBytes) {
    final payload = BytesBuilder(copy: false)
      ..addByte(0x00) // ISO-8859-1 for MIME
      ..add(ascii.encode('image/jpeg'))
      ..addByte(0x00) // Null terminator MIME
      ..addByte(0x03) // Picture type: Cover (front)
      ..addByte(0x00) // Empty description (null-terminated)
      ..add(imageBytes);

    final data = payload.toBytes();
    final frame = BytesBuilder(copy: false)
      ..add(ascii.encode('APIC'))
      ..add(_uint32BigEndian(data.length))
      ..add(const [0x00, 0x00])
      ..add(data);

    return frame.toBytes();
  }

  static Uint8List _encodeUtf16LeWithBom(String text) {
    final units = text.codeUnits;
    final out = Uint8List(2 + units.length * 2);
    out[0] = 0xFF;
    out[1] = 0xFE;
    for (var i = 0; i < units.length; i++) {
      out[2 + i * 2] = units[i] & 0xFF;
      out[2 + i * 2 + 1] = (units[i] >> 8) & 0xFF;
    }
    return out;
  }

  static Uint8List _uint32BigEndian(int value) {
    return Uint8List.fromList([
      (value >> 24) & 0xFF,
      (value >> 16) & 0xFF,
      (value >> 8) & 0xFF,
      value & 0xFF,
    ]);
  }
}

class _ParsedId3 {
  final List<_RawId3Frame> frames;
  const _ParsedId3(this.frames);
}

class _RawId3Frame {
  final String id;
  final Uint8List flags;
  final Uint8List data;

  const _RawId3Frame({
    required this.id,
    required this.flags,
    required this.data,
  });
}
