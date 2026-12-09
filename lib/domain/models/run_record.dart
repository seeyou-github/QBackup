enum RunStatus {
  pending,
  running,
  success,
  partial,
  failed,
  cancelled,

  /// 用户暂停：不是终态，进度页给「继续」；检查点保留，续跑跳过已完成文件，
  /// 停在半路的那个文件从头重来。
  paused,
  interrupted,
}

enum RunPhase {
  idle,
  preflight,
  scan,
  plan,
  compress,
  transfer,
  verify,
  finalize,
}

class AppErrorSummary {
  const AppErrorSummary({required this.code, this.message});

  final String code;
  final String? message;

  factory AppErrorSummary.fromJson(Map<String, dynamic> json) =>
      AppErrorSummary(
        code: json['code'] as String? ?? '',
        message: json['message'] as String?,
      );

  Map<String, dynamic> toJson() => {
    'code': code,
    if (message != null) 'message': message,
  };
}

/// 运行记录（设计文档 §5.5）；[checkpoint] 原样对应 runs.checkpoint_json。
class RunRecord {
  const RunRecord({
    required this.id,
    required this.taskId,
    this.status = RunStatus.pending,
    this.phase = RunPhase.idle,
    required this.startedAt,
    this.finishedAt,
    this.plannedFiles = 0,
    this.plannedBytes = 0,
    this.doneFiles = 0,
    this.doneBytes = 0,
    this.deletedFiles = 0,
    this.skippedFiles = 0,
    this.error,
    this.checkpoint = const <String, dynamic>{},
  });

  final String id;
  final String taskId;
  final RunStatus status;
  final RunPhase phase;
  final DateTime startedAt;
  final DateTime? finishedAt;
  final int plannedFiles;
  final int plannedBytes;
  final int doneFiles;
  final int doneBytes;
  final int deletedFiles;
  final int skippedFiles;
  final AppErrorSummary? error;
  final Map<String, dynamic> checkpoint;

  RunRecord copyWith({
    RunStatus? status,
    RunPhase? phase,
    DateTime? finishedAt,
    int? plannedFiles,
    int? plannedBytes,
    int? doneFiles,
    int? doneBytes,
    int? deletedFiles,
    int? skippedFiles,
    AppErrorSummary? error,
    bool clearError = false,
    Map<String, dynamic>? checkpoint,
  }) => RunRecord(
    id: id,
    taskId: taskId,
    status: status ?? this.status,
    phase: phase ?? this.phase,
    startedAt: startedAt,
    finishedAt: finishedAt ?? this.finishedAt,
    plannedFiles: plannedFiles ?? this.plannedFiles,
    plannedBytes: plannedBytes ?? this.plannedBytes,
    doneFiles: doneFiles ?? this.doneFiles,
    doneBytes: doneBytes ?? this.doneBytes,
    deletedFiles: deletedFiles ?? this.deletedFiles,
    skippedFiles: skippedFiles ?? this.skippedFiles,
    error: clearError ? null : (error ?? this.error),
    checkpoint: checkpoint ?? this.checkpoint,
  );

  factory RunRecord.fromJson(Map<String, dynamic> json) => RunRecord(
    id: json['id'] as String? ?? '',
    taskId: json['taskId'] as String? ?? '',
    status: _enumByName(
      RunStatus.values,
      json['status'] as String?,
      RunStatus.pending,
    ),
    phase: _enumByName(
      RunPhase.values,
      json['phase'] as String?,
      RunPhase.idle,
    ),
    startedAt:
        _dateOf(json['startedAt']) ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    finishedAt: _dateOf(json['finishedAt']),
    plannedFiles: json['plannedFiles'] as int? ?? 0,
    plannedBytes: json['plannedBytes'] as int? ?? 0,
    doneFiles: json['doneFiles'] as int? ?? 0,
    doneBytes: json['doneBytes'] as int? ?? 0,
    deletedFiles: json['deletedFiles'] as int? ?? 0,
    skippedFiles: json['skippedFiles'] as int? ?? 0,
    error: json['error'] is Map
        ? AppErrorSummary.fromJson(_mapOf(json['error']))
        : null,
    checkpoint: _mapOf(json['checkpoint']),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'taskId': taskId,
    'status': status.name,
    'phase': phase.name,
    'startedAt': startedAt.toUtc().toIso8601String(),
    if (finishedAt != null) 'finishedAt': finishedAt!.toUtc().toIso8601String(),
    'plannedFiles': plannedFiles,
    'plannedBytes': plannedBytes,
    'doneFiles': doneFiles,
    'doneBytes': doneBytes,
    'deletedFiles': deletedFiles,
    'skippedFiles': skippedFiles,
    if (error != null) 'error': error!.toJson(),
    'checkpoint': checkpoint,
  };
}

DateTime? _dateOf(Object? value) {
  if (value is String) return DateTime.tryParse(value);
  return null;
}

Map<String, dynamic> _mapOf(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};

T _enumByName<T extends Enum>(List<T> values, String? name, T fallback) {
  if (name == null) return fallback;
  for (final value in values) {
    if (value.name == name) return value;
  }
  throw FormatException('Unknown enum value: $name');
}
