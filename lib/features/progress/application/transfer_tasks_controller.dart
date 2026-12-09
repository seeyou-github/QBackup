import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/logging/app_logger.dart';
import '../../../data/services/remote_download_service.dart';
import '../../../data/services/remote_upload_service.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_entry.dart';
import '../../../domain/models/run_record.dart';
import '../../../domain/models/transfer_task.dart';
import '../../../domain/run/progress.dart';
import '../../../domain/services/remote_service.dart';
import '../../../platform/foreground_service.dart';

/// 传输任务列表 + 运行中任务的实时进度。
class TransferTasksState {
  const TransferTasksState({
    this.tasks = const [],
    this.progress = const {},
    this.cancelling = const {},
    this.loaded = false,
  });

  /// 最新的在前（含已结束的，永久保留）。
  final List<TransferTask> tasks;

  /// 正在跑的任务的实时进度（速度/剩余时间这些不落盘的指标）。
  final Map<String, RunProgress> progress;

  /// 已点取消、但还在收尾的任务。
  final Set<String> cancelling;

  /// 持久化记录是否读完；读完前后列表都可以显示（先显示空）。
  final bool loaded;

  TransferTasksState copyWith({
    List<TransferTask>? tasks,
    Map<String, RunProgress>? progress,
    Set<String>? cancelling,
    bool? loaded,
  }) => TransferTasksState(
    tasks: tasks ?? this.tasks,
    progress: progress ?? this.progress,
    cancelling: cancelling ?? this.cancelling,
    loaded: loaded ?? this.loaded,
  );
}

final transferTasksProvider =
    NotifierProvider<TransferTasksController, TransferTasksState>(
      TransferTasksController.new,
    );

/// 一条正在跑的传输：只活在本进程里，结束后立刻从表里摘掉。
///
/// 留着底层服务是为了「取消」：只置标记的话，正在流的大文件会一直传完
/// （可能几分钟），用户看到的就是「点了没反应」。
class _RunningTransfer {
  _RunningTransfer(this.service);

  final RemoteService service;
  bool cancelled = false;
  bool cancelling = false;
}

/// 远端传输（下载 / 上传）的任务链。
///
/// 和 [RunController] 分开是刻意的：那里是「一次只能跑一个任务」的运行态，
/// 传输却要一条一条留在进度页里（第二条不能把第一条顶掉），而且不需要
/// 清单/校验/日志。所以传输自己记账：开始就把任务写进列表并落盘，跑完再落
/// 一次；同时允许多条并行，互不干扰。
class TransferTasksController extends Notifier<TransferTasksState> {
  final ForegroundService _foreground = ForegroundService();
  final Map<String, _RunningTransfer> _running = {};
  int _foregroundRefs = 0;
  bool _disposed = false;

  /// 首次读取持久化记录的完成信号：新增任务必须等它读完再插、否则会被
  /// 「读到的旧列表」覆盖掉。
  late Future<void> _ready;

  @override
  TransferTasksState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    // 记录读取不能阻塞首帧：先把空列表交出去，读完再通知一次。
    _ready = _loadSaved();
    return const TransferTasksState();
  }

  Future<void> _loadSaved() async {
    try {
      final store = await ref.read(transferTaskStoreProvider.future);
      final saved = await store.load();
      // 上次没跑完就退出了：标成「已中断」，否则会一直显示「运行中」。
      final tasks = [
        for (final task in saved)
          task.active
              ? task.copyWith(status: TransferTaskStatus.interrupted)
              : task,
      ];
      _publish(tasks: tasks, loaded: true);
    } on Object catch (error) {
      AppLogger.instance.warn('transfer', 'tasks.loadFailed', {
        'message': '$error',
      });
      _publish(loaded: true);
    }
  }

  /// 开始一条下载：立刻进列表并落盘，随后在后台跑，**不阻塞调用方**。
  ///
  /// 并发是允许的：每条传输有自己的连接与取消标记，一条失败/取消不影响别的。
  Future<void> startDownload({
    required RemoteConfig remote,
    required List<RemoteEntry> entries,
    required String targetDir,
    required String label,
  }) async {
    final task = await _enqueue(
      kind: TransferTaskKind.download,
      label: label,
      targetDir: targetDir,
      remote: remote,
    );
    await _runDownload(task, remote, entries);
  }

  /// 开始一条上传：语义与 [startDownload] 一致，只是方向反过来。
  ///
  /// [files] 是「本地绝对路径 → 远端目标路径」，目录上传时由调用方展开好。
  Future<void> startUpload({
    required RemoteConfig remote,
    required List<({String local, String remote})> files,
    required String targetDir,
    required String label,
  }) async {
    final task = await _enqueue(
      kind: TransferTaskKind.upload,
      label: label,
      targetDir: targetDir,
      remote: remote,
    );
    await _runUpload(task, remote, files);
  }

  /// 建记录、进列表、落盘——两个方向共用的开头。
  Future<TransferTask> _enqueue({
    required TransferTaskKind kind,
    required String label,
    required String targetDir,
    required RemoteConfig remote,
  }) async {
    await _ready;
    final prefix = kind == TransferTaskKind.upload ? 'up' : 'dl';
    final task = TransferTask(
      id: '$prefix-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}',
      label: label,
      kind: kind,
      targetDir: targetDir,
      status: TransferTaskStatus.running,
      startedAt: DateTime.now().toUtc(),
    );
    _publish(tasks: [task, ...state.tasks]);
    await _persist();
    AppLogger.instance.info('transfer', 'start', {
      'id': task.id,
      'kind': kind.name,
      'remote': remote.name,
      'target': targetDir,
    });
    return task;
  }

  /// 取消一条还在跑的传输：置标记 + 断掉在途连接。
  void cancel(String id) {
    final running = _running[id];
    if (running == null || running.cancelling) return;
    running.cancelling = true;
    running.cancelled = true;
    final service = running.service;
    if (service is RemoteTransferAbort) {
      (service as RemoteTransferAbort).abortTransfers();
    }
    _publish(cancelling: {...state.cancelling, id});
    AppLogger.instance.info('transfer', 'cancel', {'id': id});
  }

  /// 取消全部在跑的传输（Android 通知上的「取消」按钮）。
  void cancelAll() {
    for (final id in _running.keys.toList()) {
      cancel(id);
    }
  }

  /// 进度页「清空」：丢掉已结束的传输记录并落盘。
  ///
  /// 还在跑的留着——那不是「记录」，是一条正在写的任务；清空顺手把它掐掉
  /// 只会让人以为点了删除把文件也删了。
  Future<void> clearFinished() async {
    await _ready;
    final keep = [
      for (final task in state.tasks)
        if (task.active) task,
    ];
    if (keep.length == state.tasks.length) return;
    _publish(tasks: keep);
    await _persist();
  }

  Future<void> _runDownload(
    TransferTask task,
    RemoteConfig remote,
    List<RemoteEntry> entries,
  ) async {
    final service = ref.read(remoteServiceProvider);
    final running = _RunningTransfer(service);
    _running[task.id] = running;
    await _foregroundBegin(task.label);
    final download = RemoteDownloadService(
      service: service,
      remote: remote,
      targetDir: task.targetDir,
      isCancelled: () => running.cancelled,
    );
    try {
      final items = await download.plan(entries);
      if (running.cancelled) {
        await _finish(task.id, TransferTaskStatus.cancelled, 'run.cancelled');
        return;
      }
      final pump = _begin(
        task.id,
        files: items.length,
        bytes: items.fold<int>(0, (sum, item) => sum + item.size),
      );
      final outcome = await download.run(
        items,
        onFile: (item, ok) => ok
            ? pump.fileDone(item.entry.path, item.size)
            : pump.fileFailed(item.entry.path),
        onBytes: (item, done) => pump.bytes(item.entry.path, done),
      );
      await _settle(
        task.id,
        pump,
        outcome.done,
        outcome.failed,
        outcome.errorCode,
      );
    } on Object catch (error, stack) {
      await _abort(task.id, running, error, stack, {'target': task.targetDir});
    } finally {
      await _release(task.id);
    }
  }

  Future<void> _runUpload(
    TransferTask task,
    RemoteConfig remote,
    List<({String local, String remote})> files,
  ) async {
    final service = ref.read(remoteServiceProvider);
    final running = _RunningTransfer(service);
    _running[task.id] = running;
    await _foregroundBegin(task.label);
    final upload = RemoteUploadService(
      service: service,
      remote: remote,
      isCancelled: () => running.cancelled,
    );
    try {
      final items = await upload.plan(files);
      if (running.cancelled) {
        await _finish(task.id, TransferTaskStatus.cancelled, 'run.cancelled');
        return;
      }
      final pump = _begin(
        task.id,
        files: items.length,
        bytes: items.fold<int>(0, (sum, item) => sum + item.size),
      );
      final outcome = await upload.run(
        items,
        onFile: (item, ok) => ok
            ? pump.fileDone(item.remotePath, item.size)
            : pump.fileFailed(item.remotePath),
        onBytes: (item, done) => pump.bytes(item.remotePath, done),
      );
      await _settle(
        task.id,
        pump,
        outcome.done,
        outcome.failed,
        outcome.errorCode,
      );
    } on Object catch (error, stack) {
      await _abort(task.id, running, error, stack, {'target': task.targetDir});
    } finally {
      await _release(task.id);
    }
  }

  /// 建进度聚合器并把它挂到这一条任务上，返回按文件/字节驱动的泵。
  _ProgressPump _begin(
    String taskId, {
    required int files,
    required int bytes,
  }) {
    final aggregator = ProgressAggregator()..setPhase(RunPhase.transfer);
    aggregator.begin(phase: RunPhase.transfer, files: files, bytes: bytes);
    _patch(taskId, (value) => value.copyWith(totalFiles: files));
    _publishProgress(taskId, aggregator.snapshot());
    return _ProgressPump(
      aggregator,
      (snapshot) => _publishProgress(taskId, snapshot),
    );
  }

  /// 一批传完：按「取消 / 全成 / 全败 / 部分」定性并收尾。
  Future<void> _settle(
    String taskId,
    _ProgressPump pump,
    int done,
    int failed,
    String? errorCode,
  ) async {
    final status = switch (errorCode) {
      'run.cancelled' => TransferTaskStatus.cancelled,
      _ when failed == 0 => TransferTaskStatus.success,
      _ when done == 0 => TransferTaskStatus.failed,
      _ => TransferTaskStatus.partial,
    };
    await _finish(
      taskId,
      status,
      errorCode,
      progress: pump.aggregator.snapshot(),
    );
  }

  /// 抛异常收尾：取消会强行断掉连接，抛出来的是网络错误——算「已取消」。
  Future<void> _abort(
    String taskId,
    _RunningTransfer running,
    Object error,
    StackTrace stack,
    Map<String, Object?> fields,
  ) async {
    if (running.cancelled) {
      await _finish(taskId, TransferTaskStatus.cancelled, 'run.cancelled');
      return;
    }
    AppLogger.instance.exception('transfer', 'run.failed', error, stack, {
      'id': taskId,
      ...fields,
    });
    await _finish(taskId, TransferTaskStatus.failed, '$error');
  }

  /// 收尾清理：摘掉运行态、关通知、清实时进度、落盘。
  Future<void> _release(String taskId) async {
    _running.remove(taskId);
    await _foregroundEnd();
    _publishProgress(taskId, null);
    await _persist();
  }

  Future<void> _finish(
    String id,
    TransferTaskStatus status,
    String? errorCode, {
    RunProgress? progress,
  }) async {
    _patch(
      id,
      (value) => value.copyWith(
        status: status,
        finishedAt: DateTime.now().toUtc(),
        doneFiles: progress?.doneFiles,
        failedFiles: progress?.failedFiles,
        doneBytes: progress?.doneBytes,
        errorCode: errorCode,
        clearError: errorCode == null,
      ),
    );
    AppLogger.instance.info('transfer', 'finish', {
      'id': id,
      'status': status.name,
      'error': errorCode ?? '',
    });
    // 收尾了就别再挂着「正在取消」：行已经定性为已取消/失败，按钮也不该
    // 一直显示「取消中」。
    if (state.cancelling.contains(id)) {
      _publish(cancelling: {...state.cancelling}..remove(id));
    }
    await _persist();
  }

  void _patch(String id, TransferTask Function(TransferTask task) change) {
    final tasks = <TransferTask>[];
    var changed = false;
    for (final task in state.tasks) {
      if (task.id == id) {
        changed = true;
        tasks.add(change(task));
      } else {
        tasks.add(task);
      }
    }
    if (!changed) return;
    _publish(tasks: tasks);
    _updateForeground();
  }

  void _publishProgress(String id, RunProgress? progress) {
    final next = {...state.progress};
    if (progress == null) {
      next.remove(id);
    } else {
      next[id] = progress;
    }
    _publish(progress: next);
    _updateForeground();
  }

  void _publish({
    List<TransferTask>? tasks,
    Map<String, RunProgress>? progress,
    Set<String>? cancelling,
    bool? loaded,
  }) {
    if (_disposed) return;
    state = state.copyWith(
      tasks: tasks,
      progress: progress,
      cancelling: cancelling == null ? null : {...cancelling},
      loaded: loaded,
    );
  }

  Future<void> _persist() async {
    try {
      final store = await ref.read(transferTaskStoreProvider.future);
      await store.save(state.tasks);
    } on Object catch (error) {
      AppLogger.instance.warn('transfer', 'tasks.saveFailed', {
        'message': '$error',
      });
    }
  }

  /// Android 前台通知：多条传输共享一个通知，按引用计数开关。
  Future<void> _foregroundBegin(String label) async {
    if (_foregroundRefs++ > 0) return;
    _foreground.onCancel(cancelAll);
    await _foreground.start(taskName: label);
  }

  Future<void> _foregroundEnd() async {
    if (--_foregroundRefs > 0) return;
    _foregroundRefs = 0;
    _foreground.onCancel(null);
    await _foreground.stop();
  }

  void _updateForeground() {
    final running = [
      for (final task in state.tasks)
        if (task.active) task,
    ];
    if (running.isEmpty) return;
    final done = running.fold<int>(0, (sum, task) => sum + task.doneFiles);
    final total = running.fold<int>(0, (sum, task) => sum + task.totalFiles);
    if (total <= 0) return;
    unawaited(_foreground.update(done: done, total: total));
  }
}

/// 把「每个文件的累计字节」汇总成整体进度，并节流推给界面。
///
/// 传输层给的是「这个文件累计传到哪了」，多文件并发时不能简单累加增量：
/// 重试会让累计值回退，增量法会重复计数。这里按绝对值收口（见
/// [ProgressAggregator.setDoneBytes]），已完成的文件单独累加。
class _ProgressPump {
  _ProgressPump(this.aggregator, this._publish);

  final ProgressAggregator aggregator;
  final void Function(RunProgress snapshot) _publish;

  /// 在途文件 → 已传字节。
  final Map<String, int> _inflight = {};
  int _completedBytes = 0;
  DateTime _lastPublish = DateTime.fromMillisecondsSinceEpoch(0);

  void fileDone(String key, int size) {
    _inflight.remove(key);
    _completedBytes += size;
    aggregator.fileDone();
    _sync();
    _publish(aggregator.snapshot());
  }

  void fileFailed(String key) {
    _inflight.remove(key);
    aggregator.fileFailed();
    _sync();
    _publish(aggregator.snapshot());
  }

  /// 分块回调很密：200ms 汇总一次，界面不抖、也不用每次都 setState。
  void bytes(String key, int done) {
    if (done <= 0) return;
    _inflight[key] = done;
    _sync();
    final now = DateTime.now();
    if (now.difference(_lastPublish) < const Duration(milliseconds: 200)) {
      return;
    }
    _lastPublish = now;
    _publish(aggregator.snapshot());
  }

  void _sync() {
    aggregator.setDoneBytes(
      _completedBytes +
          _inflight.values.fold<int>(0, (sum, value) => sum + value),
    );
  }
}
