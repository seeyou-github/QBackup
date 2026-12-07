import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/logging/app_logger.dart';
import '../../domain/models/run_item.dart';
import '../../domain/models/run_record.dart';
import '../../domain/run/run_store.dart';
import '../config/json_file_store.dart';

/// 运行记录：`AppData/temp/runs/`。
///
/// 两个文件各司其职：
/// - `index.json`：运行摘要（每次运行一条，保留最近 [maxRuns] 条）；
/// - `<runId>.items.jsonl`：文件级明细，**追加写**。
///
/// 明细为什么要追加而不是整份重写：一次同步可能涉及 11 万个文件，每条都整份
/// 重写的话写入量随文件数平方增长。追加写是 O(1)，同一文件被多次记录时
/// 读取阶段按 `relPath + action` 取最后一条，语义与原「先记 pending 再记 ok」
/// 的覆盖行为一致。
class RunRepository implements RunHistoryWriter {
  RunRepository(this._index, this._directory);

  /// 在指定目录下建一份仓库（测试、CLI 用）。
  static RunRepository inDirectory(Directory dir) => RunRepository(
    JsonFileStore(() async => p.join(dir.path, 'index.json')),
    () async => dir,
  );

  /// `temp/runs/index.json`。
  final JsonFileStore _index;

  /// `temp/runs` 目录（明细文件按 runId 落在里面）。
  final Future<Directory> Function() _directory;

  /// 摘要最多保留多少条；超出后旧记录（连同明细文件）一起清掉。
  static const maxRuns = 100;

  /// 明细追加的串行队列：并发传输会同时写同一个文件。
  Future<void> _queue = Future<void>.value();

  /// 进度更新先攒着：一次运行可能每秒刷好几次进度，每次都整份重写 index.json
  /// 太浪费。这里按 [flushDelay] 合并——真正的写入量从「每文件一次」降到
  /// 「每半秒一次」，而读取前会强制落盘，读到的永远是最新状态。
  final Map<String, RunRecord> _pending = {};
  Timer? _flushTimer;

  static const flushDelay = Duration(milliseconds: 500);

  /// 停掉定时器并把攒着的更新写下去（容器销毁时调用）。
  Future<void> dispose() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    await _flushPending();
  }

  // ---------------------------------------------------------------- 运行摘要

  @override
  Future<void> save(RunRecord record) => _writeRecord(record);

  @override
  Future<void> update(RunRecord record) async {
    _pending[record.id] = record;
    _flushTimer ??= Timer(flushDelay, () {
      _flushTimer = null;
      unawaited(_flushPending());
    });
  }

  /// 把攒下的进度更新一次性写进 index.json。
  Future<void> _flushPending() async {
    if (_pending.isEmpty) return;
    final batch = Map<String, RunRecord>.of(_pending);
    _pending.clear();
    final dropped = <String>[];
    await _index.update((data) {
      final runs = _records(data);
      for (final record in batch.values) {
        final index = runs.indexWhere((item) => item.id == record.id);
        if (index >= 0) {
          runs[index] = record;
        } else {
          runs.add(record);
        }
      }
      runs.sort((a, b) => b.startedAt.compareTo(a.startedAt));
      final kept = runs.take(maxRuns).toList();
      final keptIds = {for (final item in kept) item.id};
      dropped.addAll([
        for (final item in runs)
          if (!keptIds.contains(item.id)) item.id,
      ]);
      data['version'] = 1;
      data['runs'] = [for (final item in kept) item.toJson()];
    });
    for (final id in dropped) {
      await _deleteItems(id);
    }
  }

  Future<void> _writeRecord(RunRecord record) async {
    // 立即写入的记录比攒着的那份新，避免随后的 flush 用旧值覆盖它。
    _pending.remove(record.id);
    final dropped = <String>[];
    await _index.update((data) {
      final runs = _records(data);
      final index = runs.indexWhere((item) => item.id == record.id);
      if (index >= 0) {
        runs[index] = record;
      } else {
        runs.add(record);
      }
      runs.sort((a, b) => b.startedAt.compareTo(a.startedAt));
      final kept = runs.take(maxRuns).toList();
      final keptIds = {for (final item in kept) item.id};
      dropped.addAll([
        for (final item in runs)
          if (!keptIds.contains(item.id)) item.id,
      ]);
      data['version'] = 1;
      data['runs'] = [for (final item in kept) item.toJson()];
    });
    // 被挤出去的记录，明细文件一起删掉，免得 temp 越滚越大。
    for (final id in dropped) {
      await _deleteItems(id);
    }
  }

  Future<RunRecord?> find(String id) async {
    await _flushPending();
    for (final record in _records(await _index.read())) {
      if (record.id == id) return record;
    }
    return null;
  }

  Future<RunRecord?> latestForTask(String taskId) async {
    final records = await listForTask(taskId, limit: 1);
    return records.isEmpty ? null : records.first;
  }

  Future<List<RunRecord>> listForTask(String taskId, {int limit = 20}) async {
    final all = await listRecent(limit: maxRuns);
    return all.where((item) => item.taskId == taskId).take(limit).toList();
  }

  /// 跨任务最近运行，供进度页历史列表使用。
  Future<List<RunRecord>> listRecent({int limit = 30}) async {
    await _flushPending();
    final all = _records(await _index.read())
      ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return all.take(limit).toList();
  }

  /// 应用启动时把上次遗留的 running 记录标记为 interrupted。
  Future<int> interruptRunning() => _mutateStatus(
    (record) => record.status == RunStatus.running,
    RunStatus.interrupted,
  );

  /// 放弃中断的运行：标记为 cancelled 并补 finishedAt。
  Future<int> abandon(String runId) => _mutateStatus(
    (record) => record.id == runId && record.status == RunStatus.interrupted,
    RunStatus.cancelled,
  );

  Future<int> _mutateStatus(
    bool Function(RunRecord) match,
    RunStatus target,
  ) async {
    var changed = 0;
    final now = DateTime.now().toUtc();
    await _flushPending();
    await _index.update((data) {
      final runs = _records(data);
      for (var i = 0; i < runs.length; i++) {
        if (!match(runs[i])) continue;
        runs[i] = runs[i].copyWith(status: target, finishedAt: now);
        changed++;
      }
      if (changed > 0) {
        data['version'] = 1;
        data['runs'] = [for (final item in runs) item.toJson()];
      }
    });
    return changed;
  }

  /// 清空全部运行记录（明细跟着一起删）。进度页右上角「清空」用。
  Future<void> clearAll() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    _pending.clear();
    await _index.update((data) {
      data['version'] = 1;
      data['runs'] = const <Object?>[];
    });
    try {
      final dir = await _directory();
      if (await dir.exists()) {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is File && entity.path.endsWith('.items.jsonl')) {
            await entity.delete();
          }
        }
      }
    } on FileSystemException catch (error, stack) {
      AppLogger.instance.exception('run', 'clearItems.failed', error, stack);
    }
  }

  // ---------------------------------------------------------------- 文件明细

  /// 底层写入：同一 (runId, relPath, action) 以最后一行为准。
  Future<void> upsertItem({
    required String runId,
    required String relPath,
    required String action,
    required String status,
    int bytes = 0,
    int? mtime,
    int durationMs = 0,
    String? errorCode,
  }) => _append(runId, {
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

  /// 写入一条运行明细（任务详情用）。
  @override
  Future<void> recordItem(String runId, RunItem item) =>
      _append(runId, item.toJson());

  /// 某次运行的文件明细，按路径排序（列表要稳定，不能随写入顺序抖动）。
  Future<List<RunItem>> listItems(String runId) async {
    final file = await _itemsFile(runId);
    if (!await file.exists()) return const [];
    final merged = <String, RunItem>{};
    try {
      for (final line in await file.readAsLines()) {
        if (line.trim().isEmpty) continue;
        final raw = jsonDecode(line);
        if (raw is! Map) continue;
        final item = RunItem.fromJson(raw.cast<String, Object?>());
        // 后写的覆盖先写的：pending → ok / failed 走的就是这条路。
        merged['${item.relPath}\u0000${item.action.name}'] = item;
      }
    } on Object catch (error, stack) {
      // 末尾半行（写到一半被杀）不该让整次明细都读不出来。
      AppLogger.instance.exception('run', 'items.readFailed', error, stack, {
        'runId': runId,
      });
    }
    final items = merged.values.toList()
      ..sort((a, b) => a.relPath.compareTo(b.relPath));
    return items;
  }

  Future<File> _itemsFile(String runId) async {
    final dir = await _directory();
    return File(p.join(dir.path, '$runId.items.jsonl'));
  }

  Future<void> _append(String runId, Map<String, Object?> item) {
    final next = _queue.then((_) async {
      final file = await _itemsFile(runId);
      await file.parent.create(recursive: true);
      await file.writeAsString(
        '${jsonEncode(item)}\n',
        mode: FileMode.append,
        flush: true,
      );
    });
    // 队列只负责顺序；一次写失败不该把后续明细一起带停。
    _queue = next.catchError((Object _) {});
    return next;
  }

  Future<void> _deleteItems(String runId) async {
    try {
      final file = await _itemsFile(runId);
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // 删不掉留着也无妨：下次 clearAll 还会扫一遍。
    }
  }

  List<RunRecord> _records(Map<String, Object?> data) =>
      JsonFileStore.objectsOf(data, 'runs', RunRecord.fromJson);
}
