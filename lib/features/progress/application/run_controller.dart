import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/app_info.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../data/archive/archive_engine.dart';
import '../../../data/services/compress_run_coordinator.dart';
import '../../../data/services/direct_run_service.dart';
import '../../../data/services/remote_download_service.dart';
import '../../../domain/models/archive.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_entry.dart';
import '../../../domain/models/run_record.dart';
import '../../../domain/models/task.dart';
import '../../../domain/models/transfer_settings.dart';
import '../../../domain/services/remote_service.dart';
import '../../../domain/planning/compress_planner.dart';
import '../../../domain/run/compress_run.dart';
import '../../../domain/run/progress.dart';
import '../../../domain/scanning/local_scanner.dart';
import '../../../platform/foreground_service.dart';
import '../../profile/application/transfer_settings_controller.dart';
import '../../profile/application/verify_mode_controller.dart';

/// 文件都传完了，只有校验清单没写进去。
///
/// 单独拿出来是因为它跟「传输失败」不是一回事：文件已经在目标端了，重跑整个
/// 任务只会白白再传一遍，正确做法是只补写清单（见 [RunController.retryManifest]）。
const manifestErrorCode = 'integrity.manifest';

/// 进度页日志：阶段切换或单文件结果。
class RunLogEvent {
  const RunLogEvent.phase(RunPhase this.phase) : path = null, ok = true;

  const RunLogEvent.file(String this.path, this.ok) : phase = null;

  final RunPhase? phase;
  final String? path;
  final bool ok;
}

/// 压缩队列行的状态。
enum CompressQueueStatus { running, done, failed, deleted }

/// 进度页的压缩队列行：一个产物一行（文件名、百分比、字节数）。
class CompressQueueItem {
  const CompressQueueItem({
    required this.name,
    required this.files,
    required this.bytes,
    this.fraction = 0,
    this.status = CompressQueueStatus.running,
  });

  final String name;
  final int files;

  /// 该产物的输入字节数（压缩阶段的分母）。
  final int bytes;

  /// 0~1 的产物内进度。
  final double fraction;
  final CompressQueueStatus status;

  CompressQueueItem copyWith({double? fraction, CompressQueueStatus? status}) =>
      CompressQueueItem(
        name: name,
        files: files,
        bytes: bytes,
        fraction: fraction ?? this.fraction,
        status: status ?? this.status,
      );
}

class RunViewState {
  const RunViewState({
    this.task,
    this.label,
    this.record,
    this.progress,
    this.log = const [],
    this.compressQueue = const [],
    this.running = false,
    this.cancelling = false,
    this.errorCode,
    this.sessionOnly = false,
  });

  final Task? task;

  /// 不是任务驱动的运行（例如远端页的下载）时展示的标题。
  final String? label;
  final RunRecord? record;
  final RunProgress? progress;
  final List<RunLogEvent> log;

  /// 压缩模式的产物队列；直连模式为空。
  final List<CompressQueueItem> compressQueue;
  final bool running;

  /// 已点取消、但还在等最后一个文件/连接收尾。
  ///
  /// 断连是异步的：点了取消到真正停下之间可能有一两秒，界面必须立刻给出
  /// 反馈（按钮变「正在取消…」），否则用户会以为点了没反应。
  final bool cancelling;
  final String? errorCode;

  /// 临时运行：没有任务、没有 RunRecord，只活在本次会话里。
  ///
  /// 目前只有远端页的「下载」用得上。它不写 runs 表，所以软件退出后不会留下
  /// 任何记录；[ProgressPage] 据此把它排除在「最近运行」历史之外。
  final bool sessionOnly;

  RunViewState copyWith({
    Task? task,
    String? label,
    RunRecord? record,
    RunProgress? progress,
    List<RunLogEvent>? log,
    List<CompressQueueItem>? compressQueue,
    bool? running,
    bool? cancelling,
    String? errorCode,
    bool? sessionOnly,
  }) => RunViewState(
    task: task ?? this.task,
    label: label ?? this.label,
    record: record ?? this.record,
    progress: progress ?? this.progress,
    log: log ?? this.log,
    compressQueue: compressQueue ?? this.compressQueue,
    running: running ?? this.running,
    cancelling: cancelling ?? this.cancelling,
    errorCode: errorCode ?? this.errorCode,
    sessionOnly: sessionOnly ?? this.sessionOnly,
  );
}

final runControllerProvider = NotifierProvider<RunController, RunViewState>(
  RunController.new,
);

/// 直连运行的 UI 侧控制器：持有进行中的服务实例以支持取消，
/// 并把阶段/文件事件转为进度页日志。
class RunController extends Notifier<RunViewState> {
  DirectRunService? _service;
  CompressRunCoordinator? _coordinator;
  RemoteDownloadService? _download;
  bool _downloadCancelled = false;
  final ForegroundService _foreground = ForegroundService();
  final Map<String, CompressQueueItem> _queue = {};
  String? _runId;
  RunPhase? _lastPhase;

  @override
  RunViewState build() => const RunViewState();

  Future<void> start(Task task, {String? password}) async {
    if (state.running) {
      // 静默 return 会让用户以为「点了执行但什么都没发生」——任务列表没记录、
      // 目标目录没产物，却查不到任何线索。至少要在日志里说清楚是被哪次运行挡住了。
      AppLogger.instance.warn('run', 'start.skipped', {
        'taskId': task.id,
        'name': task.name,
        'runningTaskId': state.task?.id ?? '',
        'phase': state.progress?.phase.name ?? '',
      });
      return;
    }
    if (task.mode == TransferMode.compress) {
      await _startCompress(task, password);
      return;
    }
    final service = await _buildService();
    final runId =
        'run-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    _runId = runId;
    await _execute(
      service: service,
      task: task,
      runId: runId,
      invoke: () => service.run(
        task,
        runId: runId,
        onPhase: _appendPhase,
        onFile: _appendFile,
        onProgress: _onProgress,
      ),
    );
  }

  /// 继续一次 interrupted 运行：跳过已完成路径，重新扫描未完成部分。
  Future<void> resume(Task task, RunRecord record) async {
    if (state.running) return;
    final service = await _buildService();
    _runId = record.id;
    await _execute(
      service: service,
      task: task,
      runId: record.id,
      invoke: () => service.resume(
        record.id,
        onPhase: _appendPhase,
        onFile: _appendFile,
        onProgress: _onProgress,
      ),
    );
  }

  /// 放弃中断的运行：标记为 cancelled，不再续跑。
  Future<void> abandon(RunRecord record) async {
    if (state.running) return;
    final repos = ref.read(runRepositoryProvider);
    await repos.abandon(record.id);
    state = state.copyWith(record: await repos.find(record.id));
    ref.invalidate(latestRunProvider(record.taskId));
    ref.invalidate(runHistoryProvider);
  }

  /// 远端页的「下载」：把远端条目下到本地目录，并在进度页里显示。
  ///
  /// 没有任务、没有 RunRecord，进度只按文件数/字节数走；期间同样起前台服务，
  /// Android 熄屏后不会被系统掐掉。
  Future<void> startDownload({
    required RemoteConfig remote,
    required List<RemoteEntry> entries,
    required String targetDir,
    required String label,
  }) async {
    if (state.running) {
      AppLogger.instance.warn('run', 'download.skipped', {
        'runningTaskId': state.task?.id ?? '',
        'label': state.label ?? '',
      });
      return;
    }
    _downloadCancelled = false;
    _lastPhase = RunPhase.transfer;
    // sessionOnly：下载不建 RunRecord、不写 runs 表，结果只留在本次会话的
    // 运行态里。软件退出后卡片自然消失，下次启动不会看到「上次下载」。
    state = RunViewState(
      label: label,
      running: true,
      sessionOnly: true,
      log: const [RunLogEvent.phase(RunPhase.transfer)],
    );
    AppLogger.instance.info('run', 'download.start', {
      'remote': remote.name,
      'target': targetDir,
      'entries': entries.length,
    });
    _foreground.onCancel(cancel);
    await _foreground.start(taskName: label);
    final aggregator = ProgressAggregator()..setPhase(RunPhase.transfer);
    final download = RemoteDownloadService(
      service: ref.read(remoteServiceProvider),
      remote: remote,
      targetDir: targetDir,
      isCancelled: () => _downloadCancelled,
    );
    _download = download;
    try {
      final items = await download.plan(entries);
      // 列举途中被取消：连接已被断掉，`plan` 提前返回，别再拿半份清单去下。
      if (_downloadCancelled) {
        state = state.copyWith(
          running: false,
          cancelling: false,
          errorCode: 'run.cancelled',
        );
        AppLogger.instance.info('run', 'download.cancelled', {'phase': 'plan'});
        return;
      }
      aggregator.begin(
        phase: RunPhase.transfer,
        files: items.length,
        bytes: items.fold(0, (sum, item) => sum + item.size),
      );
      _onProgress(aggregator.snapshot());
      // 与直连运行同一套口径：已完成文件的字节 + 各在途文件的累计字节，
      // 用绝对值收口，避免重试回退时重复计数。
      var completedBytes = 0;
      final inflight = <String, int>{};
      var lastBytesPublish = DateTime.fromMillisecondsSinceEpoch(0);
      void publishBytes() => aggregator.setDoneBytes(
        completedBytes + inflight.values.fold<int>(0, (sum, v) => sum + v),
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
          _onProgress(aggregator.snapshot());
          _appendFile(item.entry.path, ok);
        },
        onBytes: (item, done) {
          if (done <= 0) return;
          inflight[item.entry.path] = done;
          publishBytes();
          // 下载是逐文件串行的，分块回调仍可能很密：200ms 汇总一次足够。
          final now = DateTime.now();
          if (now.difference(lastBytesPublish) <
              const Duration(milliseconds: 200)) {
            return;
          }
          lastBytesPublish = now;
          _onProgress(aggregator.snapshot());
        },
      );
      state = state.copyWith(
        running: false,
        cancelling: false,
        progress: aggregator.snapshot(),
        errorCode: outcome.errorCode,
      );
      AppLogger.instance.info('run', 'download.done', {
        'done': outcome.done,
        'failed': outcome.failed,
        'bytes': outcome.bytes,
        'cancelled': outcome.errorCode == 'run.cancelled',
      });
    } on Object catch (error, stack) {
      // 取消时连接被强行断掉，抛出来的是网络错误——记成「已取消」而不是失败。
      if (_downloadCancelled) {
        state = state.copyWith(
          running: false,
          cancelling: false,
          errorCode: 'run.cancelled',
        );
        AppLogger.instance.info('run', 'download.cancelled', {
          'phase': 'transfer',
          'error': '$error',
        });
        return;
      }
      AppLogger.instance.exception('run', 'download.failed', error, stack, {
        'remote': remote.name,
        'target': targetDir,
      });
      state = state.copyWith(
        running: false,
        cancelling: false,
        errorCode: error is AppError ? error.code : 'remote.downloadFailed',
      );
    } finally {
      _download = null;
      _foreground.onCancel(null);
      await _foreground.stop();
    }
  }

  /// 文件都传完了、只有校验清单没写进去时，只补写清单。
  ///
  /// 返回是否补写成功；成功后把运行记录改回 success 并清掉错误码，任务列表里
  /// 那条「部分成功」也就消失了。
  Future<bool> retryManifest() async {
    final record = state.record;
    final task = state.task;
    if (state.running || record == null || task == null) return false;
    if (record.error?.code != manifestErrorCode) return false;
    final service = await _buildService();
    _service = service;
    state = state.copyWith(running: true);
    try {
      final error = await service.rewriteManifest(task, record.id);
      final repos = ref.read(runRepositoryProvider);
      if (error == null) {
        final fixed = record.copyWith(
          status: RunStatus.success,
          clearError: true,
        );
        await repos.update(fixed);
        state = state.copyWith(record: fixed, running: false, errorCode: null);
        ref.invalidate(latestRunProvider(task.id));
        ref.invalidate(runHistoryProvider);
        return true;
      }
      state = state.copyWith(running: false, errorCode: error.code);
      return false;
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'run',
        'manifest.retryFailed',
        error,
        stack,
        {'taskId': task.id, 'runId': record.id},
      );
      state = state.copyWith(
        running: false,
        errorCode: error is AppError ? error.code : manifestErrorCode,
      );
      return false;
    } finally {
      _service = null;
    }
  }

  /// 压缩模式：协调器负责状态机与 RunRecord，控制器只做事件转译。
  Future<void> _startCompress(Task task, String? password) async {
    final runId =
        'run-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    // 先把运行态立起来：后面的 store 初始化、协调器构建都可能抛异常或很慢，
    // 不先置位的话界面会停在上一屏，看起来像「点了没反应」。
    _queue.clear();
    _lastPhase = RunPhase.preflight;
    _runId = runId;
    state = RunViewState(
      task: task,
      running: true,
      log: const [RunLogEvent.phase(RunPhase.preflight)],
    );
    AppLogger.instance.info('run', 'compress.start', {
      'taskId': task.id,
      'runId': runId,
      'output': task.compress?.outputPath ?? '',
      'local': task.local.path,
      'remote': task.remote.path,
    });
    try {
      final store = await ref.read(compressSnapshotStoreProvider.future);
      final coordinator = CompressRunCoordinator(
        compress: CompressRunService(
          engine: DartArchiveEngine(),
          store: store,
          scanner: const LocalScanner(),
          planner: const CompressPlanner(),
        ),
        service: ref.read(remoteServiceProvider),
        remotes: ref.read(remoteRepositoryProvider),
        runs: ref.read(runRepositoryProvider),
        delete: switch (ref.read(remoteServiceProvider)) {
          final RemoteFileRemover remover => remover.delete,
          _ => null,
        },
      );
      _coordinator = coordinator;
      _foreground.onCancel(cancel);
      await _foreground.start(taskName: task.name);
      final record = await coordinator.run(
        task,
        password: password,
        runId: runId,
        onRunProgress: _onProgress,
        onPhase: _appendPhase,
        onArtifactStart: _onArtifactStart,
        onArchiveProgress: _onArtifactProgress,
        onArtifact: _onArtifactDone,
        onArtifactDeleted: _onArtifactDeleted,
      );
      state = state.copyWith(record: record, running: false, cancelling: false);
    } on Object catch (error, stack) {
      await _failRun(error, stack, task: task, runId: runId);
    } finally {
      _coordinator = null;
      _runId = null;
      _foreground.onCancel(null);
      await _foreground.stop();
      ref.invalidate(latestRunProvider(task.id));
      ref.invalidate(runHistoryProvider);
    }
  }

  void _onArtifactStart(String name, int files, int bytes) {
    _queue[name] = CompressQueueItem(name: name, files: files, bytes: bytes);
    _publishQueue();
  }

  void _onArtifactProgress(ArchiveProgress progress, String name) {
    final item = _queue[name];
    if (item == null) return;
    final fraction = item.bytes <= 0
        ? 0.0
        : (progress.overallBytes / item.bytes).clamp(0.0, 1.0);
    _queue[name] = item.copyWith(fraction: fraction);
    _publishQueue();
  }

  void _onArtifactDone(String name, bool ok) {
    final item = _queue[name];
    if (item != null) {
      _queue[name] = item.copyWith(
        fraction: ok ? 1 : item.fraction,
        status: ok ? CompressQueueStatus.done : CompressQueueStatus.failed,
      );
      _publishQueue();
    }
    _appendFile(name, ok);
  }

  void _onArtifactDeleted(String name) {
    _queue[name] = CompressQueueItem(
      name: name,
      files: 0,
      bytes: 0,
      fraction: 1,
      status: CompressQueueStatus.deleted,
    );
    _publishQueue();
  }

  void _publishQueue() =>
      state = state.copyWith(compressQueue: _queue.values.toList());

  Future<DirectRunService> _buildService() async {
    final service = ref.read(remoteServiceProvider);
    // 删除/移动走「按目标类型路由」的服务，不能绑死 WebDAV——本地设备目标
    // 直接调 WebDAV 实现会抛 remote.notWebdav。
    final remover = service is RemoteFileRemover
        ? service as RemoteFileRemover
        : null;
    final mover = service is RemoteFileMover
        ? service as RemoteFileMover
        : null;
    final rangeReader = service is RemoteRangeReader
        ? service as RemoteRangeReader
        : null;
    return DirectRunService(
      service: service,
      remotes: ref.read(remoteRepositoryProvider),
      tasks: ref.read(taskRepositoryProvider),
      runs: ref.read(runRepositoryProvider),
      delete: remover?.delete,
      // 清单靠 MOVE 原子替换；不给 move 会退化成直接覆盖正式文件。
      move: mover?.move,
      // L3 抽样回读需要 Range 读取能力；本地目标没有，退化成整文件回读。
      readRange: rangeReader?.readRange,
      deviceId: AppInfo.deviceLabel,
      verifyMode: ref.verifyMode,
      // 文件级并发取自全局设置（我的 → 设置 → 传输），与任务无关。
      transferSettings: await _transferSettings(),
    );
  }

  /// 传输参数：等设置真正读出来再用，避免首帧拿到出厂值。
  Future<TransferSettings> _transferSettings() async {
    try {
      return await ref.read(transferSettingsProvider.future);
    } on Object {
      return const TransferSettings();
    }
  }

  Future<void> _execute({
    required DirectRunService service,
    required Task task,
    required String runId,
    required Future<RunRecord> Function() invoke,
  }) async {
    _service = service;
    _lastPhase = RunPhase.preflight;
    state = RunViewState(
      task: task,
      running: true,
      log: const [RunLogEvent.phase(RunPhase.preflight)],
    );
    _foreground.onCancel(cancel);
    await _foreground.start(taskName: task.name);
    try {
      final record = await invoke();
      state = state.copyWith(record: record, running: false, cancelling: false);
    } on Object catch (error, stack) {
      // 只捕 AppError 是不够的：任何漏网的 IO/断言异常都会让 running 永远
      // 停在 true，界面就卡在「传输」不动（进度条满格但永远不结束）。
      // 所以这里兜住 Object，务必把状态机落回「已结束」。
      await _failRun(error, stack, task: task, runId: runId);
    } finally {
      _service = null;
      _runId = null;
      _foreground.onCancel(null);
      await _foreground.stop();
      ref.invalidate(latestRunProvider(task.id));
      ref.invalidate(runHistoryProvider);
    }
  }

  /// 把一次运行失败收敛成界面状态：记录日志、回读 RunRecord、结束运行态。
  Future<void> _failRun(
    Object error,
    StackTrace stack, {
    required Task task,
    required String runId,
  }) async {
    final appError = error is AppError
        ? error
        : AppError(
            AppErrorCategory.internal,
            code: 'run.failed',
            message: error.toString(),
          );
    AppLogger.instance.exception('run', 'controller.failed', error, stack, {
      'taskId': task.id,
      'runId': runId,
      'code': appError.code ?? '',
      'category': appError.category.name,
    });
    RunRecord? record;
    try {
      record = await ref.read(runRepositoryProvider).find(runId);
    } on Object catch (findError, findStack) {
      AppLogger.instance.exception(
        'run',
        'controller.recordReadFailed',
        findError,
        findStack,
        {'runId': runId},
      );
    }
    state = state.copyWith(
      record: record,
      running: false,
      cancelling: false,
      errorCode: appError.code,
    );
  }

  void _onProgress(RunProgress progress) {
    state = state.copyWith(progress: progress);
    unawaited(
      _foreground.update(done: progress.doneFiles, total: progress.totalFiles),
    );
  }

  void _appendFile(String path, bool ok) => _append(RunLogEvent.file(path, ok));

  void cancel() {
    // 下载没有 runId，靠自己的取消标记；只置标记的话，正在流的那个文件会
    // 一直下完（大文件可能几分钟），用户看到的就是「点了没反应」。
    if (_download != null) {
      if (_downloadCancelled) return;
      _downloadCancelled = true;
      _abortTransfers();
      state = state.copyWith(cancelling: true);
      AppLogger.instance.info('run', 'download.cancel', {'label': state.label});
      return;
    }
    final runId = _runId;
    if (runId == null) return;
    if (state.cancelling) return;
    // 先亮出「正在取消」，再去断连接：断连到真正停下之间有一两秒空窗。
    state = state.copyWith(cancelling: true);
    _coordinator?.cancel(runId);
    _service?.cancel(runId);
  }

  /// 断掉在途 HTTP 连接（WebDAV 支持时才有效）。
  ///
  /// 取消令牌只在两个文件之间检查，一个正在流的大文件不会自己停；断开底层
  /// 连接能让当前传输立刻以网络错误结束。
  void _abortTransfers() {
    final service = _download?.service;
    if (service is RemoteTransferAbort) {
      (service as RemoteTransferAbort).abortTransfers();
    }
  }

  void _appendPhase(RunPhase phase) {
    if (_lastPhase == phase) return;
    _lastPhase = phase;
    _append(RunLogEvent.phase(phase));
  }

  void _append(RunLogEvent event) {
    final log = [...state.log, event];
    if (log.length > 100) log.removeRange(0, log.length - 100);
    state = state.copyWith(log: log);
  }
}
