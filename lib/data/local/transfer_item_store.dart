import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../domain/models/transfer_task.dart';

/// 传输任务的文件明细（逐文件清单 + 每项传到哪一步）的落盘。
///
/// 一条任务一个 JSON，放在 `temp/downloads/items/`：清单可能有几百上千条路径，
/// 塞进 `tasks.json` 会让那份记录每次开始 / 结束都要整体重写一遍；拆成单文件
/// 之后，写一条任务不会碰到别的任务，清记录时删文件也干净。
///
/// 写入由控制器按节拍驱动（见 `TransferTasksController`），这里不做节流。
class TransferItemStore {
  TransferItemStore(this.directoryPath);

  /// 明细目录；为空表示不落盘（单测里的替身会传空串）。
  final String directoryPath;

  static const _extension = '.json';

  File _file(String taskId) =>
      File(p.join(directoryPath, '$taskId$_extension'));

  Future<TransferFileProgress?> load(String taskId) async {
    if (directoryPath.isEmpty) return null;
    final file = _file(taskId);
    if (!await file.exists()) return null;
    try {
      final json = jsonDecode(await file.readAsString());
      if (json is! Map) return null;
      final progress = TransferFileProgress.fromJson(
        Map<String, dynamic>.from(json),
      );
      // 空清单跟没有一样：界面上退回记录里残留的「剩余计划」更准。
      return progress.items.isEmpty ? null : progress;
    } on FormatException {
      // 明细损坏不影响传输本身：当作没存过。
      return null;
    }
  }

  Future<void> save(String taskId, TransferFileProgress progress) async {
    if (directoryPath.isEmpty) return;
    final file = _file(taskId);
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(progress.toJson()), flush: true);
  }

  /// 删掉这些任务的明细（清空记录时用）。
  Future<void> remove(Iterable<String> taskIds) async {
    if (directoryPath.isEmpty) return;
    for (final taskId in taskIds) {
      try {
        await _file(taskId).delete();
      } on FileSystemException {
        // 本来就没有：忽略。
      }
    }
  }

  /// 只留下 [keep] 里的任务明细，其余当作孤儿删掉。
  ///
  /// 任务记录最多留 100 条，超出的会被挤出列表；不清理的话明细文件会一直
  /// 攒着。启动时调一次即可。
  Future<void> prune(Set<String> keep) async {
    if (directoryPath.isEmpty) return;
    final dir = Directory(directoryPath);
    if (!await dir.exists()) return;
    await for (final entity in dir.list()) {
      if (entity is! File || !entity.path.endsWith(_extension)) continue;
      final taskId = p.basenameWithoutExtension(entity.path);
      if (keep.contains(taskId)) continue;
      try {
        await entity.delete();
      } on FileSystemException {
        // 别人刚删掉 / 正被占用：下次启动再试。
      }
    }
  }
}
