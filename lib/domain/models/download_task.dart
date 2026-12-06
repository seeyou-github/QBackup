/// 一次远端下载的结果状态。
enum DownloadTaskStatus {
  running,
  success,
  partial,
  failed,
  cancelled,
  interrupted,
}

/// 远端页「下载」的一条任务记录。
///
/// 与任务运行（[RunRecord]）不是一回事：下载没有 Task、没有清单、没有校验，
/// 只有「把远端条目落到本地目录」这件事本身。但用户要能在进度页里看到它、
/// 并且**永久保留**（重启后还在、第二条下载不会把第一条覆盖掉），所以单独
/// 落一份记录，而不是塞进运行态里。
class DownloadTask {
  const DownloadTask({
    required this.id,
    required this.label,
    required this.status,
    required this.startedAt,
    this.targetDir = '',
    this.finishedAt,
    this.totalFiles = 0,
    this.doneFiles = 0,
    this.failedFiles = 0,
    this.totalBytes = 0,
    this.doneBytes = 0,
    this.errorCode,
  });

  final String id;

  /// 显示名（远端条目名，或「名称 + 其余 N 项」）。
  final String label;

  /// 落地的本地目录；出错时用来提示「下到哪去了」。
  final String targetDir;

  final DownloadTaskStatus status;
  final DateTime startedAt;
  final DateTime? finishedAt;

  final int totalFiles;
  final int doneFiles;
  final int failedFiles;
  final int totalBytes;
  final int doneBytes;
  final String? errorCode;

  /// 还在下载（进度会继续变）。
  bool get active => status == DownloadTaskStatus.running;

  /// 已结束的时间；没结束时退回开始时间，列表右侧那两行总要有个时间。
  DateTime get displayTime => finishedAt ?? startedAt;

  /// 0~1：有字节数按字节算，否则按文件数算。
  double get fraction {
    if (totalBytes > 0) return (doneBytes / totalBytes).clamp(0.0, 1.0);
    if (totalFiles > 0) return (doneFiles / totalFiles).clamp(0.0, 1.0);
    return 0;
  }

  DownloadTask copyWith({
    DownloadTaskStatus? status,
    DateTime? finishedAt,
    int? totalFiles,
    int? doneFiles,
    int? failedFiles,
    int? totalBytes,
    int? doneBytes,
    String? errorCode,
    bool clearError = false,
  }) => DownloadTask(
    id: id,
    label: label,
    targetDir: targetDir,
    status: status ?? this.status,
    startedAt: startedAt,
    finishedAt: finishedAt ?? this.finishedAt,
    totalFiles: totalFiles ?? this.totalFiles,
    doneFiles: doneFiles ?? this.doneFiles,
    failedFiles: failedFiles ?? this.failedFiles,
    totalBytes: totalBytes ?? this.totalBytes,
    doneBytes: doneBytes ?? this.doneBytes,
    errorCode: clearError ? null : (errorCode ?? this.errorCode),
  );

  factory DownloadTask.fromJson(Map<String, dynamic> json) => DownloadTask(
    id: json['id'] as String? ?? '',
    label: json['label'] as String? ?? '',
    targetDir: json['targetDir'] as String? ?? '',
    status: DownloadTaskStatus.values.firstWhere(
      (value) => value.name == json['status'],
      orElse: () => DownloadTaskStatus.interrupted,
    ),
    startedAt: _dateOf(json['startedAt']) ?? DateTime.now().toUtc(),
    finishedAt: _dateOf(json['finishedAt']),
    totalFiles: json['totalFiles'] as int? ?? 0,
    doneFiles: json['doneFiles'] as int? ?? 0,
    failedFiles: json['failedFiles'] as int? ?? 0,
    totalBytes: json['totalBytes'] as int? ?? 0,
    doneBytes: json['doneBytes'] as int? ?? 0,
    errorCode: json['errorCode'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'targetDir': targetDir,
    'status': status.name,
    'startedAt': startedAt.toUtc().toIso8601String(),
    if (finishedAt != null) 'finishedAt': finishedAt!.toUtc().toIso8601String(),
    'totalFiles': totalFiles,
    'doneFiles': doneFiles,
    'failedFiles': failedFiles,
    'totalBytes': totalBytes,
    'doneBytes': doneBytes,
    if (errorCode != null) 'errorCode': errorCode,
  };
}

DateTime? _dateOf(Object? value) {
  if (value is String) return DateTime.tryParse(value);
  return null;
}
