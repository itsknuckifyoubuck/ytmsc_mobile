import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class Id3Writer {
  /// Zapíše čistou ID3v2.3 hlavičku (UTF-16LE + volitelný JPG obal APIC) na začátek MP3 souboru.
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

    // Mutagen v ID3v2.3 spojuje více interpretů lomítkem '/'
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

  static Uint8List _stripExistingId3v2(Uint8List bytes) {
    if (bytes.length < 10) return bytes;
    // Kontrola signatury "ID3"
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
    // Syncsafe 28-bit size
    header[6] = (payloadSize >> 21) & 0x7F;
    header[7] = (payloadSize >> 14) & 0x7F;
    header[8] = (payloadSize >> 7) & 0x7F;
    header[9] = payloadSize & 0x7F;
    return header;
  }

  static Uint8List _buildTextFrame(String frameId, String value) {
    final payload = BytesBuilder(copy: false)
      ..addByte(0x01) // UTF-16 s BOM (standard pro ID3v2.3)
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
      ..addByte(0x00) // ISO-8859-1 pro MIME
      ..add(ascii.encode('image/jpeg'))
      ..addByte(0x00) // Null terminator MIME
      ..addByte(0x03) // Picture type: Cover (front)
      ..addByte(0x00) // Prázdný popis (null-terminated)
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
