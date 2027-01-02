import 'dart:collection';
import 'dart:io';
import 'dart:math';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/download_task.dart';
import '../utils/id3_writer.dart';
import '../utils/track_parser.dart';
import 'soundcloud_service.dart';
import 'youtube_service.dart';

class DownloadQueueManager extends ChangeNotifier {
  static const _prefAlbumsKey = 'ytmsc_albums_dir';
  static const _prefSinglesKey = 'ytmsc_singles_dir';

  final YoutubeService _ytService = YoutubeService();
  final SoundCloudService _scService = SoundCloudService();

  final Queue<DownloadTask> _pending = Queue<DownloadTask>();
  final List<DownloadTask> _sessionTasks = [];
  final List<String> _logs = [];

  String _albumsDir = '';
  String _singlesDir = '';
  bool _isRunning = false;

  String get albumsDir => _albumsDir;
  String get singlesDir => _singlesDir;
  List<DownloadTask> get sessionTasks => List.unmodifiable(_sessionTasks);
  List<String> get logs => List.unmodifiable(_logs);

  List<TrackResult> get downloadedTracks {
    final tracks = <TrackResult>[];
    for (final task in _sessionTasks) {
      if (task.status == TaskStatus.done) {
        tracks.addAll(task.results);
      }
    }
    return tracks;
  }

  int get totalCount => _sessionTasks.length;
  int get errorCount =>
      _sessionTasks.where((t) => t.status == TaskStatus.error).length;
  int get activeCount => _sessionTasks
      .where((t) =>
          t.status == TaskStatus.waiting ||
          t.status == TaskStatus.downloading ||
          t.status == TaskStatus.tagging)
      .length;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _albumsDir = prefs.getString(_prefAlbumsKey) ?? '';
    _singlesDir = prefs.getString(_prefSinglesKey) ?? '';

    if (Platform.isAndroid) {
      if (_albumsDir.isEmpty || _singlesDir.isEmpty) {
        _albumsDir = _albumsDir.isEmpty
            ? '/storage/emulated/0/Music/YTMSC/Albums'
            : _albumsDir;
        _singlesDir = _singlesDir.isEmpty
            ? '/storage/emulated/0/Music/YTMSC/Singles'
            : _singlesDir;
        await _saveDirs();
      }
    } else {
      final docs = await getApplicationDocumentsDirectory();
      final defaultAlbums = '${docs.path}/YTMSC/Albums';
      final defaultSingles = '${docs.path}/YTMSC/Singles';
      var changed = false;

      if (_albumsDir.isEmpty) {
        _albumsDir = defaultAlbums;
        changed = true;
      }
      if (_singlesDir.isEmpty) {
        _singlesDir = defaultSingles;
        changed = true;
      }
      if (changed) {
        await _saveDirs();
      }
    }

    log('[READY] YTMSC Mobile ready.');
    notifyListeners();
  }

  Future<bool> setAlbumsDir(String path) => _setDir(path, isAlbums: true);

  Future<bool> setSinglesDir(String path) => _setDir(path, isAlbums: false);

  Future<bool> _setDir(String path, {required bool isAlbums}) async {
    final target = path.trim();
    if (isAlbums) {
      _albumsDir = target;
    } else {
      _singlesDir = target;
    }
    await _saveDirs();
    notifyListeners();
    return true;
  }

  Future<void> _saveDirs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefAlbumsKey, _albumsDir);
    await prefs.setString(_prefSinglesKey, _singlesDir);
  }

  void log(String msg) {
    _logs.add(msg);
    if (_logs.length > 400) {
      _logs.removeAt(0);
    }
    notifyListeners();
  }

  void updateTrackResult(String oldFilePath, TrackResult updated) {
    for (final task in _sessionTasks) {
      for (var i = 0; i < task.results.length; i++) {
        if (task.results[i].filePath == oldFilePath) {
          task.results[i] = updated;
          notifyListeners();
          return;
        }
      }
    }
  }

  Future<bool> _ensureStoragePermission() async {
    if (!Platform.isAndroid) return true;
    if (await Permission.manageExternalStorage.isGranted) return true;
    if (await Permission.storage.isGranted) return true;

    final statusManage = await Permission.manageExternalStorage.request();
    if (statusManage.isGranted) return true;

    final statusStorage = await Permission.storage.request();
    return statusStorage.isGranted;
  }

  void enqueue({
    required String url,
    required PlatformType platform,
    required ReleaseType releaseType,
  }) {
    final task = DownloadTask(
      id: _randomHex(8),
      url: url.trim(),
      platform: platform,
      releaseType: releaseType,
      albumsDir: _albumsDir,
      singlesDir: _singlesDir,
    );

    _sessionTasks.insert(0, task);
    _pending.add(task);
    log('[QUEUE +] ${url.trim()}');
    notifyListeners();

    _processNext();
  }

  void retryTask(String taskId) {
    final idx = _sessionTasks.indexWhere((t) => t.id == taskId);
    if (idx == -1) return;

    final old = _sessionTasks[idx];
    old.status = TaskStatus.waiting;
    old.progressText = 'Queued (retry)';
    old.errorMessage = null;
    old.results.clear();

    _pending.add(old);
    log('[RETRY] ${old.url}');
    notifyListeners();

    _processNext();
  }

  void clearFinished() {
    _sessionTasks.removeWhere((t) => t.status == TaskStatus.done);
    notifyListeners();
  }

  Future<void> _processNext() async {
    if (_isRunning || _pending.isEmpty) return;
    _isRunning = true;

    while (_pending.isNotEmpty) {
      final task = _pending.removeFirst();
      await _executeTask(task);
    }

    _isRunning = false;
  }

  Future<void> _executeTask(DownloadTask task) async {
    final baseDir = task.releaseType == ReleaseType.single
        ? task.singlesDir
        : task.albumsDir;
    final label =
        task.releaseType == ReleaseType.single ? 'SINGLES' : 'ALBUMS / EPs';

    task.status = TaskStatus.downloading;
    task.progressText =
        'Downloading from ${task.platform == PlatformType.ytm ? 'YouTube Music' : 'SoundCloud'}...';
    notifyListeners();

    log('\n[START] Downloading to $label:');
    log('-> ${task.url}');

    Directory? stagingDir;

    try {
      final permitted = await _ensureStoragePermission();
      if (!permitted) {
        throw Exception('Storage write permission is required.');
      }

      final targetRoot = Directory(baseDir);
      if (!await targetRoot.exists()) {
        await targetRoot.create(recursive: true);
      }

      stagingDir = Directory('${targetRoot.path}/_staging_${_randomHex(8)}');
      await stagingDir.create(recursive: true);

      final isAlbum = task.releaseType == ReleaseType.album;
      final rawTracks = task.platform == PlatformType.ytm
          ? await _ytService.downloadFromUrl(
              url: task.url,
              stagingDir: stagingDir,
              isAlbum: isAlbum,
              onLog: log,
            )
          : await _scService.downloadFromUrl(
              url: task.url,
              stagingDir: stagingDir,
              isAlbum: isAlbum,
              onLog: log,
            );

      if (rawTracks.isEmpty) {
        throw Exception('No tracks were downloaded.');
      }

      task.status = TaskStatus.tagging;
      task.progressText = 'Trimming silence, normalizing (-14 LUFS), tagging...';
      notifyListeners();

      log('[POST-PROCESS] Trimming silence (-inf dB), normalizing (-14 LUFS), writing ID3v2.3 tags...');

      final prepared = <_PreparedRecord>[];

      for (var i = 0; i < rawTracks.length; i++) {
        final raw = rawTracks[i];
        final mp3File = await _processAudioToMp3(raw.audioFile, stagingDir, i + 1);

        final baseArtists = TrackParser.splitArtists(raw.artists);
        final albumArtists = TrackParser.splitArtists(raw.albumArtists);
        final parsed = TrackParser.parseTrackTitle(
          raw.rawTitle,
          [...baseArtists, ...albumArtists],
        );

        var allArtists = TrackParser.splitArtists([
          ...baseArtists,
          ...parsed.extractedGuests,
        ]);
        if (allArtists.isEmpty) {
          allArtists = ['Unknown Artist'];
        }

        prepared.add(_PreparedRecord(
          mp3File: mp3File,
          title: parsed.title,
          artists: allArtists,
          albumArtists: albumArtists,
          album: raw.album,
          trackNo: raw.trackNo,
          coverBytes: raw.coverBytes,
        ));
      }

      if (task.releaseType == ReleaseType.single) {
        for (final rec in prepared) {
          await Id3Writer.writeTags(
            mp3File: rec.mp3File,
            title: rec.title,
            artists: rec.artists,
            albumArtists: rec.artists,
            album: 'Single',
            track: '1/1',
            disc: '1/1',
            coverJpgBytes: rec.coverBytes,
          );

          final folderName = TrackParser.sanitizeFsName(
            rec.artists.join(', '),
            isTitle: false,
          );
          final fileName =
              '${TrackParser.sanitizeFsName(rec.title, isTitle: true)}.mp3';

          final destDir = Directory('${targetRoot.path}/$folderName');
          if (!await destDir.exists()) {
            await destDir.create(recursive: true);
          }
          final destPath = '${destDir.path}/$fileName';
          final destFile = File(destPath);
          if (await destFile.exists()) {
            await destFile.delete();
          }
          await rec.mp3File.rename(destPath);

          final relPath = '$folderName/$fileName';
          log(" -> Single: $relPath | Artist='${rec.artists.join('/')}'");

          task.results.add(TrackResult(
            fileName: fileName,
            relativePath: relPath,
            filePath: destPath,
            tit2: rec.title,
            tpe1: rec.artists.join('/'),
            tpe2: rec.artists.join('/'),
            talb: 'Single',
            trck: '1/1',
            tpos: '1/1',
            hasCover: rec.coverBytes != null,
          ));
        }
      } else {
        prepared.sort((a, b) {
          final cmp = a.trackNo.compareTo(b.trackNo);
          return cmp != 0
              ? cmp
              : a.title.toLowerCase().compareTo(b.title.toLowerCase());
        });

        var common = prepared.first.artists.toSet();
        for (final r in prepared.skip(1)) {
          common = common.intersection(r.artists.toSet());
        }

        final unifiedAlbumArtists = prepared.first.albumArtists.isNotEmpty
            ? prepared.first.albumArtists
            : (common.isNotEmpty
                ? prepared.first.artists.where(common.contains).toList()
                : [prepared.first.artists.first]);

        final albumName = prepared.first.album.isNotEmpty
            ? prepared.first.album
            : 'Unknown Album';
        final albumLower =
            unifiedAlbumArtists.map((a) => a.toLowerCase()).toSet();
        final total = prepared.length;

        final folderName =
            '${TrackParser.sanitizeFsName(unifiedAlbumArtists.join(', '), isTitle: false)} - ${TrackParser.sanitizeFsName(albumName, isTitle: false)}';
        final destDir = Directory('${targetRoot.path}/$folderName');
        if (!await destDir.exists()) {
          await destDir.create(recursive: true);
        }

        for (var i = 0; i < prepared.length; i++) {
          final idx = i + 1;
          final rec = prepared[i];
          final guests = rec.artists
              .where((a) => !albumLower.contains(a.toLowerCase()))
              .toList();

          await Id3Writer.writeTags(
            mp3File: rec.mp3File,
            title: rec.title,
            artists: rec.artists,
            albumArtists: unifiedAlbumArtists,
            album: albumName,
            track: '$idx/$total',
            disc: '1/1',
            coverJpgBytes: rec.coverBytes,
          );

          final cleanFileTitle =
              TrackParser.sanitizeFsName(rec.title, isTitle: true);
          final fileName = guests.isNotEmpty
              ? '$cleanFileTitle (ft. ${TrackParser.sanitizeFsName(guests.join(', '), isTitle: false)}).mp3'
              : '$cleanFileTitle.mp3';

          final destPath = '${destDir.path}/$fileName';
          final destFile = File(destPath);
          if (await destFile.exists()) {
            await destFile.delete();
          }
          await rec.mp3File.rename(destPath);

          final relPath = '$folderName/$fileName';
          log(" -> [$idx/$total] $relPath | Artist='${rec.artists.join('/')}'");

          task.results.add(TrackResult(
            fileName: fileName,
            relativePath: relPath,
            filePath: destPath,
            tit2: rec.title,
            tpe1: rec.artists.join('/'),
            tpe2: unifiedAlbumArtists.join('/'),
            talb: albumName,
            trck: '$idx/$total',
            tpos: '1/1',
            hasCover: rec.coverBytes != null,
          ));
        }
      }

      task.status = TaskStatus.done;
      task.progressText = 'Done (${task.results.length} tracks)';
      log('[DONE] Process completed successfully.');
    } catch (e) {
      task.status = TaskStatus.error;
      task.errorMessage = e.toString().replaceFirst('Exception: ', '');
      task.progressText = 'Download error';
      log('[ERROR] ${task.errorMessage}');
    } finally {
      if (stagingDir != null && await stagingDir.exists()) {
        try {
          await stagingDir.delete(recursive: true);
        } catch (_) {}
      }
      notifyListeners();
    }
  }

  /// Trims pure silence (-inf dB) at start/end, normalizes to -14 LUFS, and outputs 320k MP3.
  Future<File> _processAudioToMp3(
    File inputFile,
    Directory stagingDir,
    int index,
  ) async {
    final outPath =
        '${stagingDir.path}/processed_${index.toString().padLeft(3, '0')}.mp3';
    final cmd =
        '-y -i "${inputFile.path}" -vn '
        '-af "silenceremove=start_periods=1:start_threshold=0,areverse,silenceremove=start_periods=1:start_threshold=0,areverse,loudnorm=I=-14:TP=-1.0:LRA=11" '
        '-ar 44100 -ac 2 -b:a 320k -f mp3 "$outPath"';

    final session = await FFmpegKit.execute(cmd);
    final returnCode = await session.getReturnCode();

    if (!ReturnCode.isSuccess(returnCode)) {
      final logs = await session.getOutput();
      throw Exception('FFmpeg audio processing failed: ${logs ?? 'unknown error'}');
    }

    return File(outPath);
  }

  String _randomHex(int length) {
    final rng = Random.secure();
    const chars = '0123456789abcdef';
    return List.generate(length, (_) => chars[rng.nextInt(chars.length)])
        .join();
  }

  @override
  void dispose() {
    _ytService.dispose();
    _scService.dispose();
    super.dispose();
  }
}

class _PreparedRecord {
  final File mp3File;
  final String title;
  final List<String> artists;
  final List<String> albumArtists;
  final String album;
  final int trackNo;
  final Uint8List? coverBytes;

  const _PreparedRecord({
    required this.mp3File,
    required this.title,
    required this.artists,
    required this.albumArtists,
    required this.album,
    required this.trackNo,
    this.coverBytes,
  });
}
