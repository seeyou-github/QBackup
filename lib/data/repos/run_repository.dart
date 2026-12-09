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

  /// 明细写入的串行队列：并发传输会同时写同一个文件，同一个 runId 的句柄
  /// 也只有一份。
  Future<void> _queue = Future<void>.value();

  /// 每个 runId 一个常开句柄。
  ///
  /// 一次同步可能写 11 万条明细，逐条「开文件 → 写 → flush → 关」的话，
  /// 光是打开文件的系统调用就比数据本身还贵；保持句柄打开后单条写入只是一次
  /// 内存拷贝，落盘按 [flushEvery] 行一批。
  final Map<String, RandomAccessFile> _handles = {};

  /// 各 runId 还没落盘的行数。
  final Map<String, int> _unflushed = {};

  /// 攒够多少行 flush 一次。明细是排错用的旁证，进程被硬杀时丢几十行可以
  /// 接受；换来的是一次执行从「11 万次 fsync」降到「1700 次」。
  static const flushEvery = 64;

  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    // 队列只负责顺序：前一个失败不该把后续写操作一起带停。
    _queue = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  /// 进度更新先攒着：一次运行可能每秒刷好几次进度，每次都整份重写 index.json
  /// 太浪费。这里按 [flushDelay] 合并——真正的写入量从「每文件一次」降到
  /// 「每半秒一次」，而读取前会强制落盘，读到的永远是最新状态。
  final Map<String, RunRecord> _pending = {};
  Timer? _flushTimer;

  static const flushDelay = Duration(milliseconds: 500);

  /// 停掉定时器、把攒着的更新与明细都写下去，再关掉所有句柄（容器销毁时调用）。
  Future<void> dispose() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    await _flushPending();
    await _serial(() async {
      for (final id in _handles.keys.toList()) {
        await _closeHandle(id);
      }
    });
  }

  // ---------------------------------------------------------------- 运行摘要

  @override
  Future<void> save(RunRecord record) => _writeRecord(record);

  @override
  Future<void> update(RunRecord record) {
    // 终态立即落盘：进程随时可能被关掉，最后的状态不该只躺在缓冲里，
    // 读完缓冲再丢一半就说不清「这轮到底成没成」。
    if (record.status != RunStatus.running) return _writeRecord(record);
    _pending[record.id] = record;
    _flushTimer ??= Timer(flushDelay, () {
      _flushTimer = null;
      unawaited(_flushPending());
    });
    return Future<void>.value();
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
    await _closeFinished(batch.values);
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
    await _closeFinished([record]);
  }

  /// 记录已经结束（成功/失败/取消/中断）→ 这个 runId 不会再有明细进来，
  /// 句柄可以放掉了：不然一次跑完到退出之前，文件一直被占用。
  Future<void> _closeFinished(Iterable<RunRecord> records) async {
    for (final record in records) {
      if (record.status == RunStatus.running) continue;
      await _serial(() => _closeHandle(record.id));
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

  /// 放弃中断/暂停的运行：标记为 cancelled 并补 finishedAt。
  Future<int> abandon(String runId) => _mutateStatus(
    (record) =>
        record.id == runId &&
        (record.status == RunStatus.interrupted ||
            record.status == RunStatus.paused),
    RunStatus.cancelled,
  );

  Future<int> _mutateStatus(
    bool Function(RunRecord) match,
    RunStatus target,
  ) async {
    var changed = 0;
    final now = DateTime.now().toUtc();
    await _flushPending();
    // 先看一眼有没有要改的：启动时「没有任何 running 记录」是常态，不必为此
    // 整份重写一遍 index.json。
    final current = _records(await _index.read());
    if (!current.any(match)) return 0;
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
    // 先放掉句柄：Windows 上有打开句柄的文件删不掉。
    await _serial(() async {
      for (final id in _handles.keys.toList()) {
        await _closeHandle(id);
      }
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
    // 先把还攒在句柄里的行落盘，否则刚写完就打开详情会少几条。
    await _serial(() => _flushHandle(runId));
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

  Future<void> _append(String runId, Map<String, Object?> item) =>
      _serial(() async {
        final handle = await _handleFor(runId);
        await handle.writeString('${jsonEncode(item)}\n');
        final buffered = (_unflushed[runId] ?? 0) + 1;
        if (buffered >= flushEvery) {
          await _flushHandle(runId);
        } else {
          _unflushed[runId] = buffered;
        }
      });

  /// 取（必要时打开）这个 runId 的常开句柄。
  Future<RandomAccessFile> _handleFor(String runId) async {
    final existing = _handles[runId];
    if (existing != null) return existing;
    final file = await _itemsFile(runId);
    await file.parent.create(recursive: true);
    final handle = await file.open(mode: FileMode.append);
    _handles[runId] = handle;
    return handle;
  }

  Future<void> _flushHandle(String runId) async {
    final handle = _handles[runId];
    if (handle == null || (_unflushed[runId] ?? 0) == 0) return;
    await handle.flush();
    _unflushed[runId] = 0;
  }

  Future<void> _closeHandle(String runId) async {
    final handle = _handles.remove(runId);
    _unflushed.remove(runId);
    if (handle == null) return;
    try {
      await handle.flush();
      await handle.close();
    } on FileSystemException {
      // 句柄已经失效（文件被外部删掉等）：没什么可补救的。
    }
  }

  Future<void> _deleteItems(String runId) async {
    // 句柄不放掉，Windows 上文件删不掉。
    await _serial(() => _closeHandle(runId));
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
