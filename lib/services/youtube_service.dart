import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

class RawDownloadedTrack {
  final File audioFile;
  final String rawTitle;
  final List<String> artists;
  final List<String> albumArtists;
  final String album;
  final int trackNo;
  final Uint8List? coverBytes;
  final bool isAlreadyMp3;

  const RawDownloadedTrack({
    required this.audioFile,
    required this.rawTitle,
    required this.artists,
    this.albumArtists = const [],
    this.album = '',
    this.trackNo = 1,
    this.coverBytes,
    this.isAlreadyMp3 = false,
  });
}

class YoutubeService {
  final YoutubeExplode _yt = YoutubeExplode();
  final http.Client _http = http.Client();
  String? _cachedVisitorData;

  void dispose() {
    _yt.close();
    _http.close();
  }

  Future<List<RawDownloadedTrack>> downloadFromUrl({
    required String url,
    required Directory stagingDir,
    bool isAlbum = false,
    void Function(String)? onLog,
  }) async {
    final log = onLog ?? (_) {};
    final uri = Uri.tryParse(url.trim());
    if (uri == null) {
      throw Exception('Invalid YouTube URL: $url');
    }

    var listId = uri.queryParameters['list'];
    final videoId = _extractVideoId(uri);

    if (listId != null && listId.toUpperCase().startsWith('RD')) {
      log('[WARN] YouTube Mix/Radio list ($listId) ignored — downloading single track.');
      listId = null;
    }

    if (isAlbum && listId != null && listId.isNotEmpty) {
      return _downloadPlaylist(
        listId,
        stagingDir: stagingDir,
        log: log,
      );
    }

    if (videoId == null || videoId.isEmpty) {
      if (listId != null && listId.isNotEmpty) {
        return _downloadPlaylist(
          listId,
          stagingDir: stagingDir,
          log: log,
        );
      }
      throw Exception('Could not extract video ID from URL: $url');
    }

    final track = await _downloadSingleVideo(
      videoId,
      stagingDir: stagingDir,
      index: 1,
      totalTracks: 1,
      forcedAlbum: isAlbum ? null : '',
      log: log,
    );
    return [track];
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

  Future<List<RawDownloadedTrack>> _downloadPlaylist(
    String listId, {
    required Directory stagingDir,
    required void Function(String) log,
  }) async {
    log('[YTM] Načítám seznam skladeb playlistu/alba ($listId)...');
    final playlist = await _yt.playlists.get(listId);
    final videos = await _yt.playlists.getVideos(listId).toList();
    if (videos.isEmpty) {
      throw Exception('Playlist nebo album neobsahuje žádné dostupné skladby.');
    }

    final albumTitle = _cleanTitle(playlist.title);
    final albumAuthor = _cleanArtist(playlist.author);
    final results = <RawDownloadedTrack>[];

    for (int i = 0; i < videos.length; i++) {
      final v = videos[i];
      log('[YTM] (${i + 1}/${videos.length}) ${v.title}');
      final track = await _downloadSingleVideo(
        v.id.value,
        stagingDir: stagingDir,
        index: i + 1,
        totalTracks: videos.length,
        forcedAlbum: albumTitle,
        forcedAlbumArtist: albumAuthor.isNotEmpty ? albumAuthor : null,
        log: log,
      );
      results.add(track);
    }

    return results;
  }

  Future<RawDownloadedTrack> _downloadSingleVideo(
    String videoId, {
    required Directory stagingDir,
    required int index,
    required int totalTracks,
    String? forcedAlbum,
    String? forcedAlbumArtist,
    required void Function(String) log,
  }) async {
    final visitorData = await _getVisitorData();
    final errors = <String>[];

    // 1. PO-Token-free mobile/VR InnerTube clients (best for YouTube Music Art Tracks)
    final clients = <Map<String, dynamic>>[
      {
        'label': 'ANDROID_VR',
        'clientName': 'ANDROID_VR',
        'clientVersion': '1.60.19',
        'clientIdHeader': '28',
        'userAgent':
            'com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
        'contextClient': {
          'clientName': 'ANDROID_VR',
          'clientVersion': '1.60.19',
          'deviceMake': 'Oculus',
          'deviceModel': 'Quest 3',
          'androidSdkVersion': 32,
          'osName': 'Android',
          'osVersion': '12L',
          'hl': 'en',
          'gl': 'US',
          if (visitorData != null) 'visitorData': visitorData,
        },
      },
      {
        'label': 'IOS',
        'clientName': 'IOS',
        'clientVersion': '20.10.4',
        'clientIdHeader': '5',
        'userAgent':
            'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
        'allowHls': true,
        'contextClient': {
          'clientName': 'IOS',
          'clientVersion': '20.10.4',
          'deviceMake': 'Apple',
          'deviceModel': 'iPhone16,2',
          'osName': 'iPhone',
          'osVersion': '18.3.2.22D82',
          'hl': 'en',
          'gl': 'US',
          if (visitorData != null) 'visitorData': visitorData,
        },
      },
      {
        'label': 'MEDIACONNECT',
        'clientName': 'MEDIACONNECT',
        'clientVersion': '1.20250115.01.00',
        'clientIdHeader': '29',
        'userAgent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
        'contextClient': {
          'clientName': 'MEDIACONNECT',
          'clientVersion': '1.20250115.01.00',
          'hl': 'en',
          'gl': 'US',
          if (visitorData != null) 'visitorData': visitorData,
        },
      },
    ];

    for (final c in clients) {
      final label = c['label'] as String;
      final userAgent = c['userAgent'] as String;
      final allowHls = (c['allowHls'] as bool?) ?? false;

      try {
        final player = await _fetchPlayerJson(
          videoId: videoId,
          clientName: c['clientName'] as String,
          clientVersion: c['clientVersion'] as String,
          clientIdHeader: c['clientIdHeader'] as String,
          userAgent: userAgent,
          contextClient: Map<String, dynamic>.from(c['contextClient'] as Map),
          visitorData: visitorData,
        );

        final streamingData = player['streamingData'] as Map<String, dynamic>?;
        final adaptive =
            (streamingData?['adaptiveFormats'] as List<dynamic>?) ?? const [];
        final audioFormats = adaptive
            .whereType<Map<String, dynamic>>()
            .where((f) {
              final mime = (f['mimeType'] as String?) ?? '';
              final u = f['url'] as String?;
              return mime.startsWith('audio/') && u != null && u.isNotEmpty;
            })
            .toList()
          ..sort((a, b) =>
              ((b['bitrate'] as num?) ?? 0).compareTo((a['bitrate'] as num?) ?? 0));

        // First try direct adaptiveFormats audio streams (works for both ANDROID_VR & IOS Art Tracks)
        Exception? lastFormatErr;
        for (final chosen in audioFormats) {
          try {
            final streamUrl = chosen['url'] as String;
            final mime = (chosen['mimeType'] as String?) ?? 'audio/mp4';
            final ext = mime.contains('webm') ? 'webm' : 'm4a';
            final outFile = File(
              '${stagingDir.path}/yt_${index.toString().padLeft(3, '0')}.$ext',
            );

            await _downloadStreamWithRange(
              Uri.parse(streamUrl),
              outFile,
              userAgent: userAgent,
            );

            return _buildTrackMetadata(
              audioFile: outFile,
              playerJson: player,
              videoId: videoId,
              index: index,
              forcedAlbum: forcedAlbum,
              forcedAlbumArtist: forcedAlbumArtist,
            );
          } catch (e) {
            lastFormatErr = Exception(e.toString());
          }
        }

        // If client supports HLS (e.g. IOS) and adaptiveFormats didn't work, try hlsManifestUrl
        if (allowHls) {
          final hlsUrl = streamingData?['hlsManifestUrl'] as String?;
          if (hlsUrl != null && hlsUrl.isNotEmpty) {
            final outFile = await _downloadIosHlsAudio(
              hlsUrl: hlsUrl,
              userAgent: userAgent,
              stagingDir: stagingDir,
              index: index,
            );
            return _buildTrackMetadata(
              audioFile: outFile,
              playerJson: player,
              videoId: videoId,
              index: index,
              forcedAlbum: forcedAlbum,
              forcedAlbumArtist: forcedAlbumArtist,
            );
          }
        }

        if (lastFormatErr != null) {
          throw lastFormatErr;
        }
        throw Exception('Žádný přímý audio stream');
      } catch (e) {
        log('[YTM] $label fallback ($e)');
        errors.add('$label: $e');
      }
    }

    // 2. YoutubeExplode fallback with explicit Safari/TV clients
    try {
      final video = await _yt.videos.get(videoId);
      final manifest = await _yt.videos.streamsClient.getManifest(
        videoId,
        ytClients: [
          YoutubeApiClient.safari,
          YoutubeApiClient.tv,
          YoutubeApiClient.mweb,
        ],
      );
      final audioStreams = manifest.audioOnly.toList()
        ..sort((a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond));

      if (audioStreams.isEmpty) {
        throw Exception('YoutubeExplode nenašel žádné audio streamy.');
      }

      Exception? lastStreamErr;
      for (final streamInfo in audioStreams) {
        try {
          final ext = streamInfo.container.name == 'webm' ? 'webm' : 'm4a';
          final outFile = File(
            '${stagingDir.path}/yt_${index.toString().padLeft(3, '0')}.$ext',
          );
          final sink = outFile.openWrite();
          try {
            await _yt.videos.streamsClient.get(streamInfo).pipe(sink);
          } finally {
            await sink.flush();
            await sink.close();
          }
          if (await outFile.exists() && await outFile.length() > 1024) {
            final parsed = _parseArtistAndTitle(video.title, video.author);
            final coverBytes = await _fetchThumbnailBytes(videoId, null);
            return RawDownloadedTrack(
              audioFile: outFile,
              rawTitle: parsed.$2,
              artists: [parsed.$1],
              albumArtists: (forcedAlbumArtist != null &&
                      forcedAlbumArtist.isNotEmpty)
                  ? [forcedAlbumArtist]
                  : [parsed.$1],
              album: forcedAlbum ?? parsed.$2,
              trackNo: index,
              coverBytes: coverBytes,
              isAlreadyMp3: false,
            );
          }
        } catch (e) {
          lastStreamErr = Exception(e.toString());
        }
      }
      if (lastStreamErr != null) throw lastStreamErr;
    } catch (e) {
      log('[YTM] YoutubeExplode fallback ($e)');
      errors.add('YoutubeExplode: $e');
    }

    // 3. Invidious public API fallback
    const invidiousInstances = [
      'https://inv.nadeko.net',
      'https://invidious.nerdvpn.de',
      'https://yewtu.be',
    ];
    for (final base in invidiousInstances) {
      try {
        final res = await _http
            .get(Uri.parse('$base/api/v1/videos/$videoId'))
            .timeout(const Duration(seconds: 12));
        if (res.statusCode != 200) continue;
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final formats =
            (data['adaptiveFormats'] as List<dynamic>?) ?? const [];
        final valid = formats
            .whereType<Map<String, dynamic>>()
            .where((f) {
              final type = (f['type'] as String?) ?? '';
              final u = f['url'] as String?;
              return type.startsWith('audio/') && u != null && u.isNotEmpty;
            })
            .toList()
          ..sort((a, b) =>
              (int.tryParse('${b['bitrate'] ?? 0}') ?? 0)
                  .compareTo(int.tryParse('${a['bitrate'] ?? 0}') ?? 0));
        if (valid.isEmpty) continue;

        final chosen = valid.first;
        final type = (chosen['type'] as String?) ?? 'audio/mp4';
        final ext = type.contains('webm') ? 'webm' : 'm4a';
        final outFile = File(
          '${stagingDir.path}/yt_${index.toString().padLeft(3, '0')}.$ext',
        );
        await _downloadStreamWithRange(
          Uri.parse(chosen['url'] as String),
          outFile,
          userAgent:
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
        );
        final rawTitle = (data['title'] as String?) ?? videoId;
        final rawAuthor = (data['author'] as String?) ?? 'Unknown Artist';
        final parsed = _parseArtistAndTitle(rawTitle, rawAuthor);
        final coverBytes = await _fetchThumbnailBytes(videoId, null);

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
          isAlreadyMp3: false,
        );
      } catch (e) {
        errors.add('Invidious($base): $e');
      }
    }

    throw Exception('Všechny metody stahování selhaly: ${errors.join(' | ')}');
  }

  Future<Map<String, dynamic>> _fetchPlayerJson({
    required String videoId,
    required String clientName,
    required String clientVersion,
    required String clientIdHeader,
    required String userAgent,
    required Map<String, dynamic> contextClient,
    Map<String, dynamic>? thirdParty,
    String? visitorData,
  }) async {
    final body = <String, dynamic>{
      'videoId': videoId,
      'contentCheckOk': true,
      'racyCheckOk': true,
      'context': {
        'client': contextClient,
        if (thirdParty != null) 'thirdParty': thirdParty,
      },
    };

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'User-Agent': userAgent,
      'X-YouTube-Client-Name': clientIdHeader,
      'X-YouTube-Client-Version': clientVersion,
      'Origin': 'https://www.youtube.com',
      if (visitorData != null) 'X-Goog-Visitor-Id': visitorData,
    };

    final res = await _http
        .post(
          Uri.parse('https://www.youtube.com/youtubei/v1/player?prettyPrint=false'),
          headers: headers,
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 15));

    if (res.statusCode != 200) {
      throw Exception('Player HTTP ${res.statusCode}');
    }

    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final playability = json['playabilityStatus'] as Map<String, dynamic>?;
    final status = (playability?['status'] as String?) ?? 'UNKNOWN';
    if (status != 'OK') {
      final reason = (playability?['reason'] as String?) ?? status;
      throw Exception('$status: $reason');
    }
    return json;
  }

  Future<File> _downloadIosHlsAudio({
    required String hlsUrl,
    required String userAgent,
    required Directory stagingDir,
    required int index,
  }) async {
    final headers = {'User-Agent': userAgent};
    final masterUri = Uri.parse(hlsUrl);
    final masterRes = await _http.get(masterUri, headers: headers);
    if (masterRes.statusCode != 200) {
      throw Exception('HLS master HTTP ${masterRes.statusCode}');
    }

    Uri? audioPlaylistUri;
    String? fallbackVariantUri;

    for (final rawLine in const LineSplitter().convert(masterRes.body)) {
      final line = rawLine.trim();
      if (line.startsWith('#EXT-X-MEDIA:') && line.contains('TYPE=AUDIO')) {
        final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(line);
        if (uriMatch != null) {
          audioPlaylistUri = masterUri.resolve(uriMatch.group(1)!);
          if (line.contains('DEFAULT=YES')) break;
        }
      } else if (line.isNotEmpty &&
          !line.startsWith('#') &&
          fallbackVariantUri == null) {
        fallbackVariantUri = line;
      }
    }

    audioPlaylistUri ??= fallbackVariantUri != null
        ? masterUri.resolve(fallbackVariantUri)
        : null;
    if (audioPlaylistUri == null) {
      throw Exception('HLS master neobsahuje audio stopu');
    }

    final mediaRes = await _http.get(audioPlaylistUri, headers: headers);
    if (mediaRes.statusCode != 200) {
      throw Exception('HLS media HTTP ${mediaRes.statusCode}');
    }

    Uri? initSegmentUri;
    final segmentUris = <Uri>[];

    for (final rawLine in const LineSplitter().convert(mediaRes.body)) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-MAP:')) {
        final m = RegExp(r'URI="([^"]+)"').firstMatch(line) ??
            RegExp(r'URI=([^,\s]+)').firstMatch(line);
        if (m != null) {
          initSegmentUri = audioPlaylistUri.resolve(m.group(1)!);
        }
      } else if (!line.startsWith('#')) {
        segmentUris.add(audioPlaylistUri.resolve(line));
      }
    }

    if (segmentUris.isEmpty) {
      throw Exception('HLS playlist neobsahuje žádné audio segmenty');
    }

    final ext = initSegmentUri != null ? 'mp4' : 'aac';
    final outFile = File(
      '${stagingDir.path}/yt_${index.toString().padLeft(3, '0')}.$ext',
    );
    final sink = outFile.openWrite();
    try {
      if (initSegmentUri != null) {
        final initRes = await _http.get(initSegmentUri, headers: headers);
        if (initRes.statusCode != 200) {
          throw Exception('HLS init segment HTTP ${initRes.statusCode}');
        }
        sink.add(initRes.bodyBytes);
      }

      for (final segUri in segmentUris) {
        final segRes = await _http.get(segUri, headers: headers);
        if (segRes.statusCode != 200) {
          throw Exception('HLS segment HTTP ${segRes.statusCode}');
        }
        sink.add(segRes.bodyBytes);
      }
    } finally {
      await sink.flush();
      await sink.close();
    }

    if (!await outFile.exists() || await outFile.length() < 1024) {
      throw Exception('Downloaded HLS audio file is empty.');
    }
    return outFile;
  }

  Future<void> _downloadStreamWithRange(
    Uri uri,
    File outFile, {
    required String userAgent,
  }) async {
    final headers = <String, String>{
      'User-Agent': userAgent,
      'Accept': '*/*',
      'Connection': 'keep-alive',
    };

    // First try direct GET
    final directReq = http.Request('GET', uri)..headers.addAll(headers);
    final directRes = await _http.send(directReq);
    if (directRes.statusCode == 200 || directRes.statusCode == 206) {
      final sink = outFile.openWrite();
      try {
        await directRes.stream.pipe(sink);
      } finally {
        await sink.flush();
        await sink.close();
      }
      if (await outFile.exists() && await outFile.length() > 1024) {
        return;
      }
    } else {
      await directRes.stream.drain<void>();
    }

    // Fallback: chunked Range requests (512 KB chunks)
    const chunkSize = 512 * 1024;
    int offset = 0;
    final sink = outFile.openWrite();
    try {
      while (true) {
        final end = offset + chunkSize - 1;
        final chunkRes = await _http.get(
          uri,
          headers: {
            ...headers,
            'Range': 'bytes=$offset-$end',
          },
        );
        if (chunkRes.statusCode != 200 && chunkRes.statusCode != 206) {
          if (offset == 0) {
            throw Exception('Stream HTTP ${chunkRes.statusCode}');
          }
          break;
        }
        final bytes = chunkRes.bodyBytes;
        if (bytes.isEmpty) break;
        sink.add(bytes);
        offset += bytes.length;
        if (bytes.length < chunkSize || chunkRes.statusCode == 200) {
          break;
        }
      }
    } finally {
      await sink.flush();
      await sink.close();
    }

    if (!await outFile.exists() || await outFile.length() < 1024) {
      throw Exception('Stream HTTP 403');
    }
  }

  Future<RawDownloadedTrack> _buildTrackMetadata({
    required File audioFile,
    required Map<String, dynamic> playerJson,
    required String videoId,
    required int index,
    String? forcedAlbum,
    String? forcedAlbumArtist,
  }) async {
    final details =
        (playerJson['videoDetails'] as Map<String, dynamic>?) ?? const {};

    final rawTitle = (details['title'] as String?) ?? videoId;
    final rawAuthor = (details['author'] as String?) ?? 'Unknown Artist';
    final parsed = _parseArtistAndTitle(rawTitle, rawAuthor);

    String? bestThumb;
    final thumbs =
        (details['thumbnail']?['thumbnails'] as List<dynamic>?) ?? const [];
    if (thumbs.isNotEmpty) {
      final last = thumbs.last as Map<String, dynamic>;
      bestThumb = last['url'] as String?;
    }

    final coverBytes = await _fetchThumbnailBytes(videoId, bestThumb);

    return RawDownloadedTrack(
      audioFile: audioFile,
      rawTitle: parsed.$2,
      artists: [parsed.$1],
      albumArtists:
          (forcedAlbumArtist != null && forcedAlbumArtist.isNotEmpty)
              ? [forcedAlbumArtist]
              : [parsed.$1],
      album: forcedAlbum ?? parsed.$2,
      trackNo: index,
      coverBytes: coverBytes,
      isAlreadyMp3: false,
    );
  }

  Future<Uint8List?> _fetchThumbnailBytes(
    String videoId,
    String? preferredUrl,
  ) async {
    // 1. Try native 1:1 square artwork from YouTube Music (lh3.googleusercontent.com)
    final ytmSquareBytes = await _fetchYtmNativeSquareCover(videoId);
    if (ytmSquareBytes != null) {
      return ytmSquareBytes;
    }

    // 2. Fallback to i.ytimg.com / player thumbnail and center-crop ("scale" / BoxFit.cover) to 1:1
    final candidates = <String>[
      'https://i.ytimg.com/vi/$videoId/maxresdefault.jpg',
      'https://i.ytimg.com/vi/$videoId/sddefault.jpg',
      if (preferredUrl != null && preferredUrl.isNotEmpty) preferredUrl,
      'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
    ];
    for (final u in candidates) {
      try {
        final res = await _http
            .get(Uri.parse(u))
            .timeout(const Duration(seconds: 8));
        if (res.statusCode == 200 && res.bodyBytes.length > 1024) {
          return _cropToSquareCover(res.bodyBytes);
        }
      } catch (_) {}
    }
    return null;
  }

  Future<Uint8List?> _fetchYtmNativeSquareCover(String videoId) async {
    try {
      final res = await _http
          .post(
            Uri.parse(
                'https://music.youtube.com/youtubei/v1/player?prettyPrint=false'),
            headers: {
              'Content-Type': 'application/json',
              'User-Agent':
                  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
              'X-YouTube-Client-Name': '67',
              'X-YouTube-Client-Version': '1.20250115.01.00',
              'Origin': 'https://music.youtube.com',
            },
            body: jsonEncode({
              'videoId': videoId,
              'context': {
                'client': {
                  'clientName': 'WEB_REMIX',
                  'clientVersion': '1.20250115.01.00',
                  'hl': 'en',
                  'gl': 'US',
                },
              },
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;

      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final thumbs = (json['videoDetails']?['thumbnail']?['thumbnails']
              as List<dynamic>?) ??
          const [];
      for (final t in thumbs.reversed) {
        if (t is! Map<String, dynamic>) continue;
        final rawUrl = t['url'] as String?;
        if (rawUrl == null || !rawUrl.contains('googleusercontent.com')) {
          continue;
        }
        final hiResUrl = rawUrl.replaceFirst(
          RegExp(r'=w\d+-h\d+[^&\s]*'),
          '=w1000-h1000-l90-rj',
        );
        final imgRes = await _http
            .get(Uri.parse(hiResUrl))
            .timeout(const Duration(seconds: 8));
        if (imgRes.statusCode == 200 && imgRes.bodyBytes.length > 1024) {
          return _cropToSquareCover(imgRes.bodyBytes);
        }
      }
    } catch (_) {}
    return null;
  }

  /// Center-crops ("scale" / BoxFit.cover) any 16:9 or 4:3 thumbnail to a 1:1 square
  /// and removes hardcoded top/bottom letterbox bars on 480x360 hqdefault thumbnails.
  Uint8List _cropToSquareCover(Uint8List rawBytes) {
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) return rawBytes;

    img.Image working = decoded;

    // 480x360 hqdefault.jpg embeds 16:9 frames inside 4:3 with 45px black bars top & bottom
    if (working.width == 480 && working.height == 360) {
      bool topBlack = true;
      bool bottomBlack = true;
      for (int x = 20; x < 460; x += 20) {
        final pTop = working.getPixel(x, 12);
        final pBot = working.getPixel(x, 348);
        if (pTop.r > 5 || pTop.g > 5 || pTop.b > 5) topBlack = false;
        if (pBot.r > 5 || pBot.g > 5 || pBot.b > 5) bottomBlack = false;
      }
      if (topBlack && bottomBlack) {
        working = img.copyCrop(working, x: 0, y: 45, width: 480, height: 270);
      }
    }

    if (working.width != working.height) {
      final size = math.min(working.width, working.height);
      final cropX = (working.width - size) ~/ 2;
      final cropY = (working.height - size) ~/ 2;
      working = img.copyCrop(
        working,
        x: cropX,
        y: cropY,
        width: size,
        height: size,
      );
    }

    if (working.width > 1000) {
      working = img.copyResize(
        working,
        width: 1000,
        height: 1000,
        interpolation: img.Interpolation.cubic,
      );
    }

    return Uint8List.fromList(img.encodeJpg(working, quality: 92));
  }

  Future<String?> _getVisitorData() async {
    if (_cachedVisitorData != null) return _cachedVisitorData;
    try {
      final res = await _http.get(
        Uri.parse('https://www.youtube.com/sw.js_data'),
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
        },
      ).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final match = RegExp(r'Cgt[a-zA-Z0-9_-]{10,}').firstMatch(res.body);
        if (match != null) {
          _cachedVisitorData = match.group(0);
          return _cachedVisitorData;
        }
      }
    } catch (_) {}
    return null;
  }

  String? _extractVideoId(Uri uri) {
    if (uri.host.contains('youtu.be')) {
      return uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
    }
    final v = uri.queryParameters['v'];
    if (v != null && v.isNotEmpty) return v;
    if (uri.pathSegments.length >= 2 &&
        (uri.pathSegments.first == 'shorts' ||
            uri.pathSegments.first == 'embed' ||
            uri.pathSegments.first == 'live')) {
      return uri.pathSegments[1];
    }
    return null;
  }

  (String, String) _parseArtistAndTitle(String rawTitle, String rawAuthor) {
    final cleanAuthor = _cleanArtist(rawAuthor);
    final cleanTitle = _cleanTitle(rawTitle);

    final separators = [' - ', ' – ', ' — '];
    for (final sep in separators) {
      final idx = cleanTitle.indexOf(sep);
      if (idx > 0 && idx < cleanTitle.length - sep.length) {
        final left = cleanTitle.substring(0, idx).trim();
        final right = cleanTitle.substring(idx + sep.length).trim();
        if (left.isNotEmpty && right.isNotEmpty) {
          return (left, right);
        }
      }
    }

    return (
      cleanAuthor.isNotEmpty ? cleanAuthor : 'Unknown Artist',
      cleanTitle.isNotEmpty ? cleanTitle : rawTitle,
    );
  }

  String _cleanArtist(String author) {
    return author
        .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s*VEVO$', caseSensitive: false), '')
        .trim();
  }

  String _cleanTitle(String title) {
    return title
        .replaceAll(
          RegExp(
            r'\s*[\(\[](?:official\s*(?:music\s*)?video|official\s*audio|lyric\s*video|lyrics|audio|visualizer|hd|4k)[\)\]]',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
  }
}
