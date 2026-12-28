enum PlatformType { ytm, sc }

enum ReleaseType { album, single }

enum TaskStatus { waiting, downloading, tagging, done, error }

class TrackResult {
  final String fileName;
  final String relativePath;
  final String tit2;
  final String tpe1;
  final String tpe2;
  final String talb;
  final String trck;
  final String tpos;
  final bool hasCover;

  const TrackResult({
    required this.fileName,
    required this.relativePath,
    required this.tit2,
    required this.tpe1,
    required this.tpe2,
    required this.talb,
    required this.trck,
    required this.tpos,
    required this.hasCover,
  });
}

class DownloadTask {
  final String id;
  final String url;
  final PlatformType platform;
  final ReleaseType releaseType;
  final String albumsDir;
  final String singlesDir;
  final DateTime createdAt;

  TaskStatus status;
  String progressText;
  String? errorMessage;
  List<TrackResult> results;

  DownloadTask({
    required this.id,
    required this.url,
    required this.platform,
    required this.releaseType,
    required this.albumsDir,
    required this.singlesDir,
    DateTime? createdAt,
    this.status = TaskStatus.waiting,
    this.progressText = 'Ve frontě',
    this.errorMessage,
    List<TrackResult>? results,
  })  : createdAt = createdAt ?? DateTime.now(),
        results = results ?? [];
}
