enum PlatformType { ytm, sc }

enum ReleaseType { album, single }

enum TaskStatus { waiting, downloading, tagging, done, error }

class TrackResult {
  final String fileName;
  final String relativePath;
  final String filePath;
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
    required this.filePath,
    required this.tit2,
    required this.tpe1,
    required this.tpe2,
    required this.talb,
    required this.trck,
    required this.tpos,
    required this.hasCover,
  });

  TrackResult copyWith({
    String? fileName,
    String? relativePath,
    String? filePath,
    String? tit2,
    String? tpe1,
    String? tpe2,
    String? talb,
    String? trck,
    String? tpos,
    bool? hasCover,
  }) {
    return TrackResult(
      fileName: fileName ?? this.fileName,
      relativePath: relativePath ?? this.relativePath,
      filePath: filePath ?? this.filePath,
      tit2: tit2 ?? this.tit2,
      tpe1: tpe1 ?? this.tpe1,
      tpe2: tpe2 ?? this.tpe2,
      talb: talb ?? this.talb,
      trck: trck ?? this.trck,
      tpos: tpos ?? this.tpos,
      hasCover: hasCover ?? this.hasCover,
    );
  }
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
    this.progressText = 'Queued',
    this.errorMessage,
    List<TrackResult>? results,
  })  : createdAt = createdAt ?? DateTime.now(),
        results = results ?? [];
}
