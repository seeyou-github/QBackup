import '../models/compress_task_snapshot.dart';

/// 备份包里的一个压缩任务快照。
///
/// **快照不能脱离任务存在**：包里一定带 taskId 与任务名，还原时按 taskId
/// 找回本地任务再决定是否覆盖；找不到任务的快照直接丢弃，绝不留下孤儿记录。
class SnapshotBackup {
  const SnapshotBackup({
    required this.taskId,
    required this.taskName,
    required this.updatedAt,
    required this.snapshot,
  });

  final String taskId;

  /// 任务名：包里自解释用（打开 JSON 能看出这份快照属于哪个任务），
  /// 匹配仍按 [taskId]，改名不会导致失配。
  final String taskName;

  /// 快照最后一次写入的时间（UTC）。还原时用它判断「包里的还是本地的更新」。
  final DateTime updatedAt;

  final CompressTaskSnapshot snapshot;

  Map<String, Object?> toJson() => {
    'name': taskName,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    ...snapshot.toJson(),
  };

  factory SnapshotBackup.fromJson(String taskId, Map<String, Object?> json) =>
      SnapshotBackup(
        taskId: taskId,
        taskName: json['name'] as String? ?? '',
        updatedAt:
            DateTime.tryParse(json['updatedAt'] as String? ?? '')?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        snapshot: CompressTaskSnapshot.fromJson(json),
      );
}
