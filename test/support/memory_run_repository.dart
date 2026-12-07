import 'dart:io';

import 'package:qbackup/data/config/json_file_store.dart';
import 'package:qbackup/data/repos/run_repository.dart';
import 'package:qbackup/domain/models/run_item.dart';
import 'package:qbackup/domain/models/run_record.dart';

import 'memory_config_store.dart';

/// 内存版运行记录仓储：**只给 widget 测试用**。
///
/// 与 [MemoryJsonStore] 同理：页面读历史的 Provider 跑在 fake-async 区，
/// `index.json` 的真实文件 IO 不会返回。`clearAll` 也不去扫明细目录——
/// 那个 `Directory.list()` 同样是真实 IO。
///
/// [save] 直接改内存树，不走父类的串行队列：那条队列的 `then` 链在
/// fake-async 区里会留下一个没人推进的微任务，把后续的 `pumpWidget` 挂死。
class MemoryRunRepository extends RunRepository {
  MemoryRunRepository._(this._store)
    : super(_store, () async => Directory('memory://runs'));

  factory MemoryRunRepository() => MemoryRunRepository._(MemoryJsonStore());

  final MemoryJsonStore _store;

  /// runId → 明细行（与父类 `_append` 写进 jsonl 的键一致）。
  final Map<String, List<Map<String, Object?>>> _items = {};

  @override
  Future<void> save(RunRecord record) => _store.update((data) {
    final records = JsonFileStore.objectsOf(data, 'runs', RunRecord.fromJson);
    final index = records.indexWhere((item) => item.id == record.id);
    if (index >= 0) {
      records[index] = record;
    } else {
      records.add(record);
    }
    records.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    data['runs'] = [for (final item in records) item.toJson()];
  });

  @override
  Future<void> upsertItem({
    required String runId,
    required String relPath,
    required String action,
    required String status,
    int bytes = 0,
    int? mtime,
    int durationMs = 0,
    String? errorCode,
  }) async {
    (_items[runId] ??= []).add({
      'relPath': relPath,
      'action': action,
      'status': status,
      'size': bytes,
      'modified': ?mtime == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              mtime,
              isUtc: true,
            ).toIso8601String(),
      if (durationMs != 0) 'durationMs': durationMs,
      'error': ?errorCode,
    });
  }

  @override
  Future<void> recordItem(String runId, RunItem item) async {
    (_items[runId] ??= []).add(item.toJson());
  }

  @override
  Future<List<RunItem>> listItems(String runId) async {
    final merged = <String, RunItem>{};
    for (final raw in _items[runId] ?? const <Map<String, Object?>>[]) {
      final item = RunItem.fromJson(raw);
      // 与父类一致：同一 (relPath, action) 后写的覆盖先写的。
      merged['${item.relPath}\u0000${item.action.name}'] = item;
    }
    final items = merged.values.toList()
      ..sort((a, b) => a.relPath.compareTo(b.relPath));
    return items;
  }

  @override
  Future<void> clearAll() async {
    await _store.update((data) {
      data['runs'] = const <Object?>[];
    });
    _items.clear();
  }
}
