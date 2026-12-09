/// 一次远端传输（下载 / 上传）的结果状态。
enum TransferTaskStatus {
  running,
  success,
  partial,
  failed,
  cancelled,

  /// 用户暂停：不是终态，进度页给「继续」；已传完的文件不重做，停在半路的
  /// 那个文件从头重传。
  paused,
  interrupted,
}

/// 传输方向：远端 → 本地（下载）/ 本地 → 远端（上传）。
enum TransferTaskKind { download, upload }

/// 计划里的一项：本地路径 + 远端路径 + 大小。
///
/// 暂停时把「还没传完的项」连同已完成计数一起存进任务记录，点继续时据此接着
/// 跑——已完成的项不在计划里，停在半路的那一项在，于是从头重传。
class TransferPlanItem {
  const TransferPlanItem({
    required this.local,
    required this.remote,
    required this.size,
  });

  final String local;
  final String remote;
  final int size;

  /// 进度聚合用的键：同一个远端路径就是同一项。
  String get key => remote;

  factory TransferPlanItem.fromJson(Map<String, dynamic> json) =>
      TransferPlanItem(
        local: json['local'] as String? ?? '',
        remote: json['remote'] as String? ?? '',
        size: json['size'] as int? ?? 0,
      );

  Map<String, dynamic> toJson() => {
    'local': local,
    'remote': remote,
    'size': size,
  };
}

/// 远端页「下载 / 上传」的一条任务记录。
///
/// 与任务运行（[RunRecord]）不是一回事：这里没有 Task、没有清单、没有校验，
/// 只有「把文件搬过去」这件事本身。但用户要能在进度页里看到它、并且**永久
/// 保留**（重启后还在、第二条不会把第一条覆盖掉），所以单独落一份记录，
/// 而不是塞进运行态里。
class TransferTask {
  const TransferTask({
    required this.id,
    required this.label,
    required this.status,
    required this.startedAt,
    this.kind = TransferTaskKind.download,
    this.remoteId = '',
    this.targetDir = '',
    this.finishedAt,
    this.totalFiles = 0,
    this.doneFiles = 0,
    this.failedFiles = 0,
    this.totalBytes = 0,
    this.doneBytes = 0,
    this.errorCode,
    this.plan = const [],
  });

  final String id;

  /// 显示名（远端条目名 / 本地文件名，或「N 个文件」）。
  final String label;

  /// 传输方向：下载写「下到哪个本地目录」，上传写「传到哪个远端目录」。
  final TransferTaskKind kind;

  /// 远端设备 id：暂停后「继续」要靠它重新取回连接配置。
  final String remoteId;

  /// 下载的落地本地目录 / 上传的目标远端目录；出错时用来提示「放到哪去了」。
  final String targetDir;

  final TransferTaskStatus status;
  final DateTime startedAt;
  final DateTime? finishedAt;

  final int totalFiles;
  final int doneFiles;
  final int failedFiles;
  final int totalBytes;
  final int doneBytes;
  final String? errorCode;

  /// 还没传完的项（暂停时写进记录，继续时据此接着跑）。
  ///
  /// 只在暂停/运行中才有内容：跑完就清空，别让一条历史记录驮着几万条路径。
  final List<TransferPlanItem> plan;

  /// 是不是上传（进度页据此换类型标签与「上传中」文案）。
  bool get isUpload => kind == TransferTaskKind.upload;

  /// 还在传输（进度会继续变）。
  bool get active => status == TransferTaskStatus.running;

  /// 用户暂停，可以继续。
  bool get paused => status == TransferTaskStatus.paused;

  /// 已结束的时间；没结束时退回开始时间，列表右侧那两行总要有个时间。
  DateTime get displayTime => finishedAt ?? startedAt;

  /// 0~1：有字节数按字节算，否则按文件数算。
  double get fraction {
    if (totalBytes > 0) return (doneBytes / totalBytes).clamp(0.0, 1.0);
    if (totalFiles > 0) return (doneFiles / totalFiles).clamp(0.0, 1.0);
    return 0;
  }

  TransferTask copyWith({
    TransferTaskStatus? status,
    DateTime? finishedAt,
    int? totalFiles,
    int? doneFiles,
    int? failedFiles,
    int? totalBytes,
    int? doneBytes,
    String? errorCode,
    bool clearError = false,
    List<TransferPlanItem>? plan,
  }) => TransferTask(
    id: id,
    label: label,
    kind: kind,
    remoteId: remoteId,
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
    plan: plan ?? this.plan,
  );

  factory TransferTask.fromJson(Map<String, dynamic> json) => TransferTask(
    id: json['id'] as String? ?? '',
    label: json['label'] as String? ?? '',
    // 旧记录都是下载，没有这个字段：缺省即 download。
    kind: TransferTaskKind.values.firstWhere(
      (value) => value.name == json['kind'],
      orElse: () => TransferTaskKind.download,
    ),
    remoteId: json['remoteId'] as String? ?? '',
    targetDir: json['targetDir'] as String? ?? '',
    status: TransferTaskStatus.values.firstWhere(
      (value) => value.name == json['status'],
      orElse: () => TransferTaskStatus.interrupted,
    ),
    startedAt: _dateOf(json['startedAt']) ?? DateTime.now().toUtc(),
    finishedAt: _dateOf(json['finishedAt']),
    totalFiles: json['totalFiles'] as int? ?? 0,
    doneFiles: json['doneFiles'] as int? ?? 0,
    failedFiles: json['failedFiles'] as int? ?? 0,
    totalBytes: json['totalBytes'] as int? ?? 0,
    doneBytes: json['doneBytes'] as int? ?? 0,
    errorCode: json['errorCode'] as String?,
    plan: [
      for (final item in (json['plan'] as List?) ?? const [])
        if (item is Map)
          TransferPlanItem.fromJson(Map<String, dynamic>.from(item)),
    ],
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'kind': kind.name,
    'remoteId': remoteId,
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
    if (plan.isNotEmpty) 'plan': [for (final item in plan) item.toJson()],
  };
}

DateTime? _dateOf(Object? value) {
  if (value is String) return DateTime.tryParse(value);
  return null;
}
