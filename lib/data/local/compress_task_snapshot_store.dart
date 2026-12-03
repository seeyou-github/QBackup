import 'dart:convert';
import 'dart:io';

import '../../domain/models/compress_task_snapshot.dart';

/// 压缩任务快照的读写（每个任务一份 JSON）。
///
/// 放在独立的 `compress/tasks/` 子目录里，与老压缩模式（同步任务内压缩）
/// 的 `<taskId>.json` 产物清单分开：两者结构不同，混读会互相覆盖。
class CompressTaskSnapshotStore {
  CompressTaskSnapshotStore(this.directory);

  final String directory;

  File _fileFor(String taskId) =>
      File('$directory${Platform.pathSeparator}$taskId.ctask.json');

  Future<CompressTaskSnapshot?> load(String taskId) async {
    final file = _fileFor(taskId);
    if (!await file.exists()) return null;
    try {
      final json = jsonDecode(await file.readAsString());
      if (json is! Map) return null;
      return CompressTaskSnapshot.fromJson(json.cast<String, Object?>());
    } on FormatException {
      // 快照损坏按「没有历史」处理：全部重新压缩，绝不静默跳过。
      return null;
    }
  }

  Future<void> save(String taskId, CompressTaskSnapshot snapshot) async {
    final file = _fileFor(taskId);
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(snapshot.toJson()), flush: true);
  }

  Future<void> delete(String taskId) async {
    final file = _fileFor(taskId);
    if (await file.exists()) await file.delete();
  }
}
