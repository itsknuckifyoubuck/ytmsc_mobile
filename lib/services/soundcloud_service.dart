import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'youtube_service.dart';

class SoundCloudService {
  final http.Client _http = http.Client();
  String? _cachedClientId;

  static const String _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static const Map<String, String> _htmlHeaders = {
    'User-Agent': _desktopUa,
    'Accept':
        'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language': 'en-US,en;q=0.9',
  };

  static const Map<String, String> _apiHeaders = {
    'User-Agent': _desktopUa,
    'Accept': 'application/json',
    'Origin': 'https://soundcloud.com',
    'Referer': 'https://soundcloud.com/',
  };

  void dispose() {
    _http.close();
  }

  Future<List<RawDownloadedTrack>> downloadFromUrl({
    required String url,
    required Directory stagingDir,
    bool isAlbum = false,
    void Function(String)? onLog,
  }) async {
    final log = onLog ?? (_) {};
    final resolvedUri = await _resolveShareUri(url.trim());
    final clientId = await _getClientId();

    final resolveEndpoint = Uri.https(
      'api-v2.soundcloud.com',
      '/resolve',
      {
        'url': resolvedUri.toString(),
        'client_id': clientId,
      },
    );

    final res = await _http
        .get(resolveEndpoint, headers: _apiHeaders)
        .timeout(const Duration(seconds: 15));

    if (res.statusCode == 401 || res.statusCode == 403) {
      // Refresh client_id once and retry
      _cachedClientId = null;
      final freshId = await _getClientId();
      final retryEndpoint = Uri.https(
        'api-v2.soundcloud.com',
        '/resolve',
        {
          'url': resolvedUri.toString(),
          'client_id': freshId,
        },
      );
      final retryRes = await _http
          .get(retryEndpoint, headers: _apiHeaders)
          .timeout(const Duration(seconds: 15));
      if (retryRes.statusCode != 200) {
        throw Exception('SoundCloud vrátil chybu HTTP ${retryRes.statusCode}.');
      }
      return _processResolvedEntity(
        jsonDecode(retryRes.body) as Map<String, dynamic>,
        clientId: freshId,
        stagingDir: stagingDir,
        isAlbum: isAlbum,
        log: log,
      );
    }

    if (res.statusCode != 200) {
      throw Exception('SoundCloud vrátil chybu HTTP ${res.statusCode}.');
    }

    return _processResolvedEntity(
      jsonDecode(res.body) as Map<String, dynamic>,
      clientId: clientId,
      stagingDir: stagingDir,
      isAlbum: isAlbum,
      log: log,
    );
  }

  Future<List<RawDownloadedTrack>> download(
    String url, {
    required Directory stagingDir,
    bool isAlbum = false,
    void Function(String)? onLog,
  }) {
    return downloadFromUrl(
      url: url,
      stagingDir: stagingDir,
      isAlbum: isAlbum,
      onLog: onLog,
    );
  }

  Future<List<RawDownloadedTrack>> downloadTracks(
    String url, {
    required Directory stagingDir,
    bool isAlbum = false,
    void Function(String)? onLog,
  }) {
    return downloadFromUrl(
      url: url,
      stagingDir: stagingDir,
      isAlbum: isAlbum,
      onLog: onLog,
    );
  }

  Future<List<RawDownloadedTrack>> _processResolvedEntity(
    Map<String, dynamic> data, {
    required String clientId,
    required Directory stagingDir,
    required bool isAlbum,
    required void Function(String) log,
  }) async {
    final kind = (data['kind'] as String?) ?? '';

    if (kind == 'playlist') {
      final rawTracks = (data['tracks'] as List<dynamic>?) ?? const [];
      if (rawTracks.isEmpty) {
        throw Exception('SoundCloud playlist/album neobsahuje žádné skladby.');
      }

      final fullTracks = await _hydratePlaylistTracks(rawTracks, clientId);
      final playlistTitle =
          ((data['title'] as String?) ?? 'SoundCloud Album').trim();
      final playlistUser =
          ((data['user']?['username'] as String?) ?? '').trim();
      final playlistArtwork = data['artwork_url'] as String?;

      final results = <RawDownloadedTrack>[];
      for (int i = 0; i < fullTracks.length; i++) {
        final t = fullTracks[i];
        log('[SC] (${i + 1}/${fullTracks.length}) ${t['title'] ?? 'Track ${i + 1}'}');
        final downloaded = await _downloadSingleTrack(
          t,
          clientId: clientId,
          stagingDir: stagingDir,
          index: i + 1,
          forcedAlbum: playlistTitle,
          forcedAlbumArtist: playlistUser.isNotEmpty ? playlistUser : null,
          fallbackArtworkUrl: playlistArtwork,
        );
        results.add(downloaded);
      }
      return results;
    }

    if (kind == 'track') {
      final downloaded = await _downloadSingleTrack(
        data,
        clientId: clientId,
        stagingDir: stagingDir,
        index: 1,
        forcedAlbum: isAlbum ? null : '',
      );
      return [downloaded];
    }

    throw Exception('Nepodporovaný typ odkazu SoundCloud: $kind');
  }

  Future<List<Map<String, dynamic>>> _hydratePlaylistTracks(
    List<dynamic> rawTracks,
    String clientId,
  ) async {
    final hydrated = <int, Map<String, dynamic>>{};
    final missingIds = <int>[];

    for (final item in rawTracks) {
      if (item is Map<String, dynamic>) {
        final id = item['id'];
        if (id is int) {
          if (item['media'] != null) {
            hydrated[id] = item;
          } else {
            missingIds.add(id);
          }
        }
      }
    }

    for (int i = 0; i < missingIds.length; i += 50) {
      final batch = missingIds.sublist(
        i,
        i + 50 > missingIds.length ? missingIds.length : i + 50,
      );
      final uri = Uri.https(
        'api-v2.soundcloud.com',
        '/tracks',
        {
          'ids': batch.join(','),
          'client_id': clientId,
        },
      );
      final res = await _http.get(uri, headers: _apiHeaders);
      if (res.statusCode == 200) {
        final list = jsonDecode(res.body) as List<dynamic>;
        for (final t in list) {
          if (t is Map<String, dynamic> && t['id'] is int) {
            hydrated[t['id'] as int] = t;
          }
        }
      }
    }

    final ordered = <Map<String, dynamic>>[];
    for (final item in rawTracks) {
      if (item is Map<String, dynamic> && item['id'] is int) {
        final full = hydrated[item['id'] as int];
        if (full != null) ordered.add(full);
      }
    }
    return ordered;
  }

  Future<RawDownloadedTrack> _downloadSingleTrack(
    Map<String, dynamic> track, {
    required String clientId,
    required Directory stagingDir,
    required int index,
    String? forcedAlbum,
    String? forcedAlbumArtist,
    String? fallbackArtworkUrl,
  }) async {
    final media = track['media'] as Map<String, dynamic>?;
    final transcodings = (media?['transcodings'] as List<dynamic>?) ?? const [];
    if (transcodings.isEmpty) {
      throw Exception(
          'Skladba nemá dostupné žádné audio streamy (geo-block nebo Go+).');
    }

    final validTranscodings =
        transcodings.whereType<Map<String, dynamic>>().toList();

    // Priority 1: Progressive direct MP3
    Map<String, dynamic>? chosen;
    for (final t in validTranscodings) {
      final fmt = t['format'] as Map<String, dynamic>?;
      final protocol = (fmt?['protocol'] as String?) ?? '';
      final mime = (fmt?['mime_type'] as String?) ?? '';
      if (protocol == 'progressive' && mime.contains('mpeg')) {
        chosen = t;
        break;
      }
    }

    // Priority 2: HLS AAC/MP4
    chosen ??= validTranscodings.cast<Map<String, dynamic>?>().firstWhere(
      (t) {
        final fmt = t?['format'] as Map<String, dynamic>?;
        final protocol = (fmt?['protocol'] as String?) ?? '';
        final mime = (fmt?['mime_type'] as String?) ?? '';
        return protocol == 'hls' && mime.contains('mp4');
      },
      orElse: () => null,
    );

    // Priority 3: Any HLS (e.g. Opus/Ogg or MP3 HLS)
    chosen ??= validTranscodings.cast<Map<String, dynamic>?>().firstWhere(
      (t) {
        final fmt = t?['format'] as Map<String, dynamic>?;
        return (fmt?['protocol'] as String?) == 'hls';
      },
      orElse: () => validTranscodings.first,
    );

    final transcodingUrl = chosen!['url'] as String?;
    if (transcodingUrl == null || transcodingUrl.isEmpty) {
      throw Exception('Chybí URL transcoding streamu.');
    }

    final fmt = chosen['format'] as Map<String, dynamic>?;
    final protocol = (fmt?['protocol'] as String?) ?? '';
    final mimeType = (fmt?['mime_type'] as String?) ?? '';

    final streamEndpoint = Uri.parse(transcodingUrl).replace(
      queryParameters: {
        ...Uri.parse(transcodingUrl).queryParameters,
        'client_id': clientId,
      },
    );

    final streamInfoRes = await _http
        .get(streamEndpoint, headers: _apiHeaders)
        .timeout(const Duration(seconds: 15));
    if (streamInfoRes.statusCode != 200) {
      throw Exception('SoundCloud stream API HTTP ${streamInfoRes.statusCode}.');
    }

    final streamJson = jsonDecode(streamInfoRes.body) as Map<String, dynamic>;
    final finalStreamUrl = streamJson['url'] as String?;
    if (finalStreamUrl == null || finalStreamUrl.isEmpty) {
      throw Exception('SoundCloud nevrátil URL audio streamu.');
    }

    final isHls = protocol == 'hls' || finalStreamUrl.contains('.m3u8');
    late final File outFile;
    late final bool isAlreadyMp3;

    if (isHls) {
      outFile = await _downloadHlsStream(
        playlistUrl: finalStreamUrl,
        mimeType: mimeType,
        stagingDir: stagingDir,
        index: index,
      );
      isAlreadyMp3 = false;
    } else {
      final isMp3 = mimeType.contains('mpeg') || finalStreamUrl.contains('.mp3');
      final ext = isMp3 ? 'mp3' : 'm4a';
      outFile = File(
        '${stagingDir.path}/sc_${index.toString().padLeft(3, '0')}.$ext',
      );
      final audioRes = await _http.get(
        Uri.parse(finalStreamUrl),
        headers: {'User-Agent': _desktopUa},
      );
      if (audioRes.statusCode != 200) {
        throw Exception('Stahování MP3 selhalo (HTTP ${audioRes.statusCode}).');
      }
      await outFile.writeAsBytes(audioRes.bodyBytes, flush: true);
      isAlreadyMp3 = isMp3;
    }

    final rawTitle = ((track['title'] as String?) ?? 'Unknown Track').trim();
    final username =
        ((track['user']?['username'] as String?) ?? 'Unknown Artist').trim();
    final parsed = _parseArtistAndTitle(rawTitle, username);

    final artworkUrl = (track['artwork_url'] as String?) ?? fallbackArtworkUrl;
    final coverBytes = await _fetchArtworkBytes(artworkUrl);

    return RawDownloadedTrack(
      audioFile: outFile,
      rawTitle: parsed.$2,
      artists: [parsed.$1],
      albumArtists:
          (forcedAlbumArtist != null && forcedAlbumArtist.isNotEmpty)
              ? [forcedAlbumArtist]
              : [parsed.$1],
      album: forcedAlbum ?? parsed.$2,
      trackNo: index,
      coverBytes: coverBytes,
      isAlreadyMp3: isAlreadyMp3,
    );
  }

  Future<File> _downloadHlsStream({
    required String playlistUrl,
    required String mimeType,
    required Directory stagingDir,
    required int index,
  }) async {
    final headers = {'User-Agent': _desktopUa};
    var currentUri = Uri.parse(playlistUrl);
    var res = await _http.get(currentUri, headers: headers);
    if (res.statusCode != 200) {
      throw Exception('SoundCloud HLS playlist HTTP ${res.statusCode}.');
    }

    var body = res.body;
    if (!body.trimLeft().startsWith('#EXTM3U')) {
      // Response is already raw audio bytes, not an M3U8 playlist
      final ext = mimeType.contains('ogg') ? 'ogg' : 'm4a';
      final directFile = File(
        '${stagingDir.path}/sc_${index.toString().padLeft(3, '0')}.$ext',
      );
      await directFile.writeAsBytes(res.bodyBytes, flush: true);
      return directFile;
    }

    // Handle master playlist variant redirection if present
    if (body.contains('#EXT-X-STREAM-INF')) {
      for (final rawLine in const LineSplitter().convert(body)) {
        final line = rawLine.trim();
        if (line.isNotEmpty && !line.startsWith('#')) {
          currentUri = currentUri.resolve(line);
          res = await _http.get(currentUri, headers: headers);
          if (res.statusCode != 200) {
            throw Exception('SoundCloud HLS variant HTTP ${res.statusCode}.');
          }
          body = res.body;
          break;
        }
      }
    }

    Uri? initSegmentUri;
    final segmentUris = <Uri>[];

    for (final rawLine in const LineSplitter().convert(body)) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#EXT-X-MAP:')) {
        final match = RegExp(r'URI="([^"]+)"').firstMatch(line) ??
            RegExp(r'URI=([^,\s]+)').firstMatch(line);
        if (match != null) {
          initSegmentUri = currentUri.resolve(match.group(1)!);
        }
      } else if (!line.startsWith('#')) {
        segmentUris.add(currentUri.resolve(line));
      }
    }

    if (segmentUris.isEmpty) {
      throw Exception('SoundCloud HLS playlist neobsahuje žádné segmenty.');
    }

    final ext = initSegmentUri != null
        ? 'mp4'
        : (mimeType.contains('ogg') || mimeType.contains('opus') ? 'ogg' : 'aac');
    final outFile = File(
      '${stagingDir.path}/sc_${index.toString().padLeft(3, '0')}.$ext',
    );

    final sink = outFile.openWrite();
    try {
      // CRITICAL: Prepend fMP4 initialization segment (ftyp + moov atoms) first!
      if (initSegmentUri != null) {
        final initRes = await _http.get(initSegmentUri, headers: headers);
        if (initRes.statusCode != 200) {
          throw Exception(
              'Chyba stažení fMP4 init segmentu (HTTP ${initRes.statusCode}).');
        }
        sink.add(initRes.bodyBytes);
      }

      for (final segUri in segmentUris) {
        final segRes = await _http.get(segUri, headers: headers);
        if (segRes.statusCode != 200) {
          throw Exception(
              'Chyba stažení HLS segmentu (HTTP ${segRes.statusCode}).');
        }
        sink.add(segRes.bodyBytes);
      }
    } finally {
      await sink.flush();
      await sink.close();
    }

    if (!await outFile.exists() || await outFile.length() < 1024) {
      throw Exception('Výsledný SoundCloud audio soubor je prázdný.');
    }

    return outFile;
  }

  Future<Uri> _resolveShareUri(String rawUrl) async {
    var current = Uri.parse(rawUrl);

    if (current.host == 'on.soundcloud.com' || current.host == 'snd.sc') {
      for (int hop = 0; hop < 8; hop++) {
        final req = http.Request('GET', current)
          ..followRedirects = false
          ..headers.addAll(_htmlHeaders);
        final streamed = await _http.send(req);
        final location = streamed.headers['location'];

        if (streamed.statusCode >= 300 &&
            streamed.statusCode < 400 &&
            location != null &&
            location.isNotEmpty) {
          await streamed.stream.drain<void>();
          current = current.resolve(location);
          if (current.host.endsWith('soundcloud.com') &&
              current.host != 'on.soundcloud.com') {
            break;
          }
          continue;
        }

        final html = await streamed.stream.bytesToString();
        final metaMatch = RegExp(
          r'https://(?:m\.)?soundcloud\.com/[a-zA-Z0-9_.-]+/[a-zA-Z0-9_./-]+',
        ).firstMatch(html);
        if (metaMatch != null) {
          current = Uri.parse(metaMatch.group(0)!);
        }
        break;
      }
    }

    final normalizedHost =
        current.host == 'm.soundcloud.com' ? 'soundcloud.com' : current.host;
    return Uri(
      scheme: 'https',
      host: normalizedHost,
      path: current.path,
    );
  }

  Future<String> _getClientId() async {
    if (_cachedClientId != null && _cachedClientId!.length == 32) {
      return _cachedClientId!;
    }

    final homeRes = await _http
        .get(Uri.parse('https://soundcloud.com'), headers: _htmlHeaders)
        .timeout(const Duration(seconds: 15));
    if (homeRes.statusCode != 200) {
      throw Exception(
          'Nepodařilo se načíst SoundCloud (HTTP ${homeRes.statusCode}).');
    }

    final inlineMatch = RegExp(
      r'(?:client_id|"client_id")\s*[:=]\s*"?([a-zA-Z0-9]{32})"?',
    ).firstMatch(homeRes.body);
    if (inlineMatch != null) {
      _cachedClientId = inlineMatch.group(1);
      return _cachedClientId!;
    }

    final scriptMatches = RegExp(
      r'https://[a-z0-9-]+\.sndcdn\.com/assets/[^"\s<>]+\.js',
    ).allMatches(homeRes.body);

    final scriptUrls = scriptMatches.map((m) => m.group(0)!).toList().reversed;
    for (final scriptUrl in scriptUrls) {
      try {
        final jsRes = await _http
            .get(Uri.parse(scriptUrl), headers: _htmlHeaders)
            .timeout(const Duration(seconds: 10));
        if (jsRes.statusCode != 200) continue;
        final idMatch = RegExp(
          r'(?:client_id|"client_id")\s*[:=]\s*"?([a-zA-Z0-9]{32})"?',
        ).firstMatch(jsRes.body);
        if (idMatch != null) {
          _cachedClientId = idMatch.group(1);
          return _cachedClientId!;
        }
      } catch (_) {}
    }

    throw Exception('Nepodařilo se získat SoundCloud client_id.');
  }

  Future<Uint8List?> _fetchArtworkBytes(String? artworkUrl) async {
    if (artworkUrl == null || artworkUrl.isEmpty) return null;
    final highRes = artworkUrl.replaceAll('-large.', '-t500x500.');
    for (final u in [highRes, artworkUrl]) {
      try {
        final res = await _http
            .get(Uri.parse(u), headers: {'User-Agent': _desktopUa})
            .timeout(const Duration(seconds: 8));
        if (res.statusCode == 200 && res.bodyBytes.length > 1024) {
          return res.bodyBytes;
        }
      } catch (_) {}
    }
    return null;
  }

  (String, String) _parseArtistAndTitle(String rawTitle, String username) {
    final separators = [' - ', ' – ', ' — '];
    for (final sep in separators) {
      final idx = rawTitle.indexOf(sep);
      if (idx > 0 && idx < rawTitle.length - sep.length) {
        final left = rawTitle.substring(0, idx).trim();
        final right = rawTitle.substring(idx + sep.length).trim();
        if (left.isNotEmpty && right.isNotEmpty) {
          if (RegExp(r'^\d{1,3}$').hasMatch(left)) {
            return (username, right);
          }
          return (left, right);
        }
      }
    }
    return (username, rawTitle);
  }
}
