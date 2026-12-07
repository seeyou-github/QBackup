import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/logging/app_logger.dart';
import '../../../data/services/remote_download_service.dart';
import '../../../domain/models/download_task.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_entry.dart';
import '../../../domain/models/run_record.dart';
import '../../../domain/run/progress.dart';
import '../../../domain/services/remote_service.dart';
import '../../../platform/foreground_service.dart';

/// 下载任务列表 + 运行中任务的实时进度。
class DownloadTasksState {
  const DownloadTasksState({
    this.tasks = const [],
    this.progress = const {},
    this.cancelling = const {},
    this.loaded = false,
  });

  /// 最新的在前（含已结束的，永久保留）。
  final List<DownloadTask> tasks;

  /// 正在跑的任务的实时进度（速度/剩余时间这些不落盘的指标）。
  final Map<String, RunProgress> progress;

  /// 已点取消、但还在收尾的任务。
  final Set<String> cancelling;

  /// 持久化记录是否读完；读完前后列表都可以显示（先显示空）。
  final bool loaded;

  DownloadTasksState copyWith({
    List<DownloadTask>? tasks,
    Map<String, RunProgress>? progress,
    Set<String>? cancelling,
    bool? loaded,
  }) => DownloadTasksState(
    tasks: tasks ?? this.tasks,
    progress: progress ?? this.progress,
    cancelling: cancelling ?? this.cancelling,
    loaded: loaded ?? this.loaded,
  );
}

final downloadTasksProvider =
    NotifierProvider<DownloadTasksController, DownloadTasksState>(
      DownloadTasksController.new,
    );

/// 一条正在跑的下载：只活在本进程里，结束后立刻从表里摘掉。
class _RunningDownload {
  _RunningDownload(this.service);

  final RemoteDownloadService service;
  bool cancelled = false;
  bool cancelling = false;
}

/// 远端下载的任务链。
///
/// 和 [RunController] 分开是刻意的：那里是「一次只能跑一个任务」的运行态，
/// 下载却要一条一条留在进度页里（第二条不能把第一条顶掉），而且不需要
/// 清单/校验/日志。所以下载自己记账：开始就把任务写进列表并落盘，跑完再落
/// 一次；同时允许多条并行，互不干扰。
class DownloadTasksController extends Notifier<DownloadTasksState> {
  final ForegroundService _foreground = ForegroundService();
  final Map<String, _RunningDownload> _running = {};
  int _foregroundRefs = 0;
  bool _disposed = false;

  /// 首次读取持久化记录的完成信号：新增任务必须等它读完再插、否则会被
  /// 「读到的旧列表」覆盖掉。
  late Future<void> _ready;

  @override
  DownloadTasksState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    // 记录读取不能阻塞首帧：先把空列表交出去，读完再通知一次。
    _ready = _loadSaved();
    return const DownloadTasksState();
  }

  Future<void> _loadSaved() async {
    try {
      final store = await ref.read(downloadTaskStoreProvider.future);
      final saved = await store.load();
      // 上次没跑完就退出了：标成「已中断」，否则会一直显示「运行中」。
      final tasks = [
        for (final task in saved)
          task.active
              ? task.copyWith(status: DownloadTaskStatus.interrupted)
              : task,
      ];
      _publish(tasks: tasks, loaded: true);
    } on Object catch (error) {
      AppLogger.instance.warn('download', 'tasks.loadFailed', {
        'message': '$error',
      });
      _publish(loaded: true);
    }
  }

  /// 开始一条下载：立刻进列表并落盘，随后在后台跑，**不阻塞调用方**。
  ///
  /// 并发是允许的：每条下载有自己的连接与取消标记，一条失败/取消不影响别的。
  Future<void> start({
    required RemoteConfig remote,
    required List<RemoteEntry> entries,
    required String targetDir,
    required String label,
  }) async {
    await _ready;
    final task = DownloadTask(
      id: 'dl-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}',
      label: label,
      targetDir: targetDir,
      status: DownloadTaskStatus.running,
      startedAt: DateTime.now().toUtc(),
    );
    _publish(tasks: [task, ...state.tasks]);
    await _persist();
    AppLogger.instance.info('download', 'start', {
      'id': task.id,
      'remote': remote.name,
      'target': targetDir,
      'entries': entries.length,
    });
    await _run(task, remote, entries);
  }

  /// 取消一条还在跑的下载：置标记 + 断掉在途连接。
  ///
  /// 只置标记的话，正在流的大文件会一直下完（可能几分钟），用户看到的就是
  /// 「点了没反应」。
  void cancel(String id) {
    final running = _running[id];
    if (running == null || running.cancelling) return;
    running.cancelling = true;
    running.cancelled = true;
    final service = running.service.service;
    if (service is RemoteTransferAbort) {
      (service as RemoteTransferAbort).abortTransfers();
    }
    _publish(cancelling: {...state.cancelling, id});
    AppLogger.instance.info('download', 'cancel', {'id': id});
  }

  /// 取消全部在跑的下载（Android 通知上的「取消」按钮）。
  void cancelAll() {
    for (final id in _running.keys.toList()) {
      cancel(id);
    }
  }

  /// 进度页「清空」：丢掉已结束的下载记录并落盘。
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

  Future<void> _run(
    DownloadTask task,
    RemoteConfig remote,
    List<RemoteEntry> entries,
  ) async {
    final download = RemoteDownloadService(
      service: ref.read(remoteServiceProvider),
      remote: remote,
      targetDir: task.targetDir,
      isCancelled: () => _running[task.id]?.cancelled ?? true,
    );
    _running[task.id] = _RunningDownload(download);
    await _foregroundBegin(task.label);
    final aggregator = ProgressAggregator()..setPhase(RunPhase.transfer);
    try {
      final items = await download.plan(entries);
      if (_running[task.id]?.cancelled ?? true) {
        await _finish(task.id, DownloadTaskStatus.cancelled, 'run.cancelled');
        return;
      }
      final totalBytes = items.fold<int>(0, (sum, item) => sum + item.size);
      aggregator.begin(
        phase: RunPhase.transfer,
        files: items.length,
        bytes: totalBytes,
      );
      _patch(task.id, (value) => value.copyWith(totalFiles: items.length));
      _publishProgress(task.id, aggregator.snapshot());

      var completedBytes = 0;
      final inflight = <String, int>{};
      var lastBytesPublish = DateTime.fromMillisecondsSinceEpoch(0);
      void publishBytes() => aggregator.setDoneBytes(
        completedBytes +
            inflight.values.fold<int>(0, (sum, value) => sum + value),
      );

      final outcome = await download.run(
        items,
        onFile: (item, ok) {
          inflight.remove(item.entry.path);
          if (ok) {
            completedBytes += item.size;
            aggregator.fileDone();
          } else {
            aggregator.fileFailed();
          }
          publishBytes();
          // 只推实时进度，不改任务对象：任务列表因此不会在每下完一个文件时
          // 换一份新 list，整页也就不会跟着重建（只有这一行在动）。
          _publishProgress(task.id, aggregator.snapshot());
        },
        onBytes: (item, done) {
          if (done <= 0) return;
          inflight[item.entry.path] = done;
          publishBytes();
          // 分块回调很密：200ms 汇总一次，界面不抖、也不用每次都 setState。
          final now = DateTime.now();
          if (now.difference(lastBytesPublish) <
              const Duration(milliseconds: 200)) {
            return;
          }
          lastBytesPublish = now;
          _publishProgress(task.id, aggregator.snapshot());
        },
      );

      final snapshot = aggregator.snapshot();
      final status = switch (outcome) {
        RemoteDownloadOutcome(errorCode: 'run.cancelled') =>
          DownloadTaskStatus.cancelled,
        RemoteDownloadOutcome(failed: 0) => DownloadTaskStatus.success,
        RemoteDownloadOutcome(done: 0) => DownloadTaskStatus.failed,
        _ => DownloadTaskStatus.partial,
      };
      await _finish(task.id, status, outcome.errorCode, progress: snapshot);
    } on Object catch (error, stack) {
      // 取消会强行断掉连接，抛出来的是网络错误——算「已取消」，不算失败。
      if (_running[task.id]?.cancelled ?? false) {
        await _finish(task.id, DownloadTaskStatus.cancelled, 'run.cancelled');
        return;
      }
      AppLogger.instance.exception('download', 'run.failed', error, stack, {
        'id': task.id,
        'target': task.targetDir,
      });
      await _finish(task.id, DownloadTaskStatus.failed, '$error');
    } finally {
      _running.remove(task.id);
      await _foregroundEnd();
      _publishProgress(task.id, null);
      await _persist();
    }
  }

  Future<void> _finish(
    String id,
    DownloadTaskStatus status,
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
    AppLogger.instance.info('download', 'finish', {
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

  void _patch(String id, DownloadTask Function(DownloadTask task) change) {
    final tasks = <DownloadTask>[];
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
    List<DownloadTask>? tasks,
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
      final store = await ref.read(downloadTaskStoreProvider.future);
      await store.save(state.tasks);
    } on Object catch (error) {
      AppLogger.instance.warn('download', 'tasks.saveFailed', {
        'message': '$error',
      });
    }
  }

  /// Android 前台通知：多条下载共享一个通知，按引用计数开关。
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
