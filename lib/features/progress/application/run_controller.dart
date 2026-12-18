import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/app_info.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../data/archive/archive_engine.dart';
import '../../../data/services/compress_run_coordinator.dart';
import '../../../data/services/direct_run_service.dart';
import '../../../data/services/target_resolver.dart';
import '../../../domain/models/archive.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/run_record.dart';
import '../../../domain/models/sync_trash.dart';
import '../../../domain/models/task.dart';
import '../../../domain/models/transfer_settings.dart';
import '../../../domain/services/remote_service.dart';
import '../../../domain/planning/compress_planner.dart';
import '../../../domain/run/compress_run.dart';
import '../../../domain/run/progress.dart';
import '../../../domain/scanning/local_scanner.dart';
import '../../../platform/foreground_service.dart';
import '../../profile/application/transfer_settings_controller.dart';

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
    this.record,
    this.progress,
    this.log = const [],
    this.compressQueue = const [],
    this.running = false,
    this.cancelling = false,
    this.pausing = false,
    this.errorCode,
  });

  final Task? task;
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

  /// 已点暂停、但还在等当前文件/连接收尾；停下来之后记录会变成 `paused`，
  /// 界面换成「继续」。
  final bool pausing;
  final String? errorCode;

  /// 这次运行是用户暂停的（不是取消、也不是失败）：进度页给「继续」。
  bool get paused => record?.status == RunStatus.paused;

  RunViewState copyWith({
    Task? task,
    RunRecord? record,
    RunProgress? progress,
    List<RunLogEvent>? log,
    List<CompressQueueItem>? compressQueue,
    bool? running,
    bool? cancelling,
    bool? pausing,
    String? errorCode,
    bool clearError = false,
  }) => RunViewState(
    task: task ?? this.task,
    record: record ?? this.record,
    progress: progress ?? this.progress,
    log: log ?? this.log,
    compressQueue: compressQueue ?? this.compressQueue,
    running: running ?? this.running,
    cancelling: cancelling ?? this.cancelling,
    pausing: pausing ?? this.pausing,
    errorCode: clearError ? null : (errorCode ?? this.errorCode),
  );
}

final runControllerProvider = NotifierProvider<RunController, RunViewState>(
  RunController.new,
);

/// 不在任务表里的临时运行（如远端页「同步到本地/远端」）的显示名。
///
/// 运行记录只存 taskId，进度页查任务表拿不到名字时用这里的兜底，避免历史里
/// 露出一串 `pane-sync-...`。
class RunTaskNameOverrides extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => const {};

  void record(String id, String name) {
    if (id.isEmpty || name.isEmpty || state[id] == name) return;
    state = {...state, id: name};
  }
}

final runTaskNameOverridesProvider =
    NotifierProvider<RunTaskNameOverrides, Map<String, String>>(
      RunTaskNameOverrides.new,
    );

/// 直连运行的 UI 侧控制器：持有进行中的服务实例以支持取消，
/// 并把阶段/文件事件转为进度页日志。
class RunController extends Notifier<RunViewState> {
  DirectRunService? _service;
  CompressRunCoordinator? _coordinator;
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
    ref.read(runTaskNameOverridesProvider.notifier).record(task.id, task.name);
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

  /// 继续一次 paused / interrupted 运行：跳过已完成路径，重新扫描未完成部分。
  ///
  /// 压缩任务没有检查点可续（协调器每次重新比对，只重压有变动的产物），所以
  /// 用同一个 runId 重新起一轮：停在一半的那个压缩包没有写进快照，续跑时会被
  /// 判成「待压缩」从头再压一遍。
  Future<void> resume(Task task, RunRecord record, {String? password}) async {
    if (state.running) return;
    if (task.mode == TransferMode.compress) {
      await _startCompress(task, password, runId: record.id);
      return;
    }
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
    // 暂停在队首的局域网同步任务被放弃：通知接收端把对应任务收尾为已取消。
    unawaited(_notifyBatchCancelled(record));
    state = state.copyWith(record: await repos.find(record.id));
    ref.invalidate(latestRunProvider(record.taskId));
    ref.invalidate(runHistoryProvider);
  }

  /// 进度页「清空」：把已经结束的那次运行从卡片上撤掉。
  ///
  /// 正在跑的不动——清历史不是停任务，用户点「清空」时最不想看到的是自己的
  /// 传输被顺手掐掉。
  void dismissFinished() {
    if (state.running) return;
    state = const RunViewState();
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
  ///
  /// [runId] 由「继续」传入：复用暂停的那条记录，历史里不会多出一条半截的。
  Future<void> _startCompress(
    Task task,
    String? password, {
    String? runId,
  }) async {
    final id =
        runId ??
        'run-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    // 先把运行态立起来：后面的 store 初始化、协调器构建都可能抛异常或很慢，
    // 不先置位的话界面会停在上一屏，看起来像「点了没反应」。
    _queue.clear();
    _lastPhase = RunPhase.preflight;
    _runId = id;
    state = RunViewState(
      task: task,
      running: true,
      log: const [RunLogEvent.phase(RunPhase.preflight)],
    );
    AppLogger.instance.info('run', 'compress.start', {
      'taskId': task.id,
      'runId': id,
      'resumed': runId != null,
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
        runId: id,
        onRunProgress: _onProgress,
        onPhase: _appendPhase,
        onArtifactStart: _onArtifactStart,
        onArchiveProgress: _onArtifactProgress,
        onArtifact: _onArtifactDone,
        onArtifactDeleted: _onArtifactDeleted,
      );
      state = state.copyWith(
        record: record,
        running: false,
        cancelling: false,
        pausing: false,
      );
    } on Object catch (error, stack) {
      await _failRun(error, stack, task: task, runId: id);
    } finally {
      _coordinator = null;
      _runId = null;
      _foreground.onCancel(null);
      await _foreground.stop();
      ref.invalidate(latestRunProvider(task.id));
      ref.invalidate(runHistoryProvider);
      _notifyRunFinished();
    }
  }

  /// 一次运行结束：让自动备份知道「该重新看一遍了」。
  ///
  /// 运行本身不写配置，但跑完往往意味着任务状态、目标目录内容都变了，用户
  /// 也希望这时远端能拿到一份新备份。真正要不要传由调度器的摘要比对与
  /// minGap 决定，这里只负责敲门。
  void _notifyRunFinished() {
    try {
      ref.read(configRevisionProvider.notifier).bump();
    } on Object {
      // 容器已销毁（退出中）：不必再通知。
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
    return DirectRunService(
      service: service,
      remotes: ref.read(remoteRepositoryProvider),
      tasks: ref.read(taskRepositoryProvider),
      runs: ref.read(runRepositoryProvider),
      delete: remover?.delete,
      // 清单靠 MOVE 原子替换；不给 move 会退化成直接覆盖正式文件。
      move: mover?.move,
      deviceId: AppInfo.deviceLabel,
      // 文件级并发取自全局设置（我的 → 设置 → 传输），与任务无关。
      transferSettings: await _transferSettings(),
      // 「同步不删除文件」同样是全局设置，读不到就按默认（开）走。
      keepDeleted: await _keepDeleted(),
    );
  }

  /// 「同步不删除文件」：等设置真正读出来再跑，别拿首帧的出厂值做决定。
  Future<bool> _keepDeleted() async {
    try {
      final raw = await ref
          .read(settingsRepositoryProvider)
          .getString(SyncTrash.settingKey);
      return SyncTrash.parse(raw);
    } on Object {
      return SyncTrash.defaultEnabled;
    }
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
      state = state.copyWith(
        record: record,
        running: false,
        cancelling: false,
        pausing: false,
      );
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
      _notifyRunFinished();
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
    // 暂停走的是同一条异常通道（断连会抛网络错误），但它不是失败：
    // 记录已经是 paused，界面只该显示「已暂停 + 继续」。
    final paused = record?.status == RunStatus.paused;
    state = state.copyWith(
      record: record,
      running: false,
      cancelling: false,
      pausing: false,
      errorCode: paused ? null : appError.code,
      clearError: paused,
    );
  }

  /// 已暂停的局域网同步运行被放弃时，把 cancelled 状态同步给接收端。
  Future<void> _notifyBatchCancelled(RunRecord record) async {
    try {
      final task = await ref
          .read(taskRepositoryProvider)
          .findById(record.taskId);
      if (task == null || task.direction.isRemoteToLocal) return;
      final remote = await resolveTargetConfig(
        ref.read(remoteRepositoryProvider),
        task.remote,
      );
      if (remote == null || remote.kind != RemoteKind.lan) return;
      final service = ref.read(remoteServiceProvider);
      final control = service is RemoteUploadBatchControl
          ? service as RemoteUploadBatchControl
          : null;
      if (control == null) return;
      await control.setUploadBatchState(
        remote,
        task.id,
        RemoteUploadBatchState.cancelled,
      );
    } on Object catch (error) {
      AppLogger.instance.debug('run', 'batchState.syncFailed', {
        'runId': record.id,
        'state': RemoteUploadBatchState.cancelled.name,
        'error': '$error',
      });
    }
  }

  void _onProgress(RunProgress progress) {
    state = state.copyWith(progress: progress);
    unawaited(
      _foreground.update(done: progress.doneFiles, total: progress.totalFiles),
    );
  }

  void _appendFile(String path, bool ok) => _append(RunLogEvent.file(path, ok));

  void cancel() {
    final runId = _runId;
    if (runId == null) return;
    if (state.cancelling) return;
    // 先亮出「正在取消」，再去断连接：断连到真正停下之间有一两秒空窗。
    state = state.copyWith(cancelling: true, pausing: false);
    _coordinator?.cancel(runId);
    _service?.cancel(runId);
  }

  /// 暂停：动作与取消相同（立刻断连），区别是收尾记成 `paused` 并保留检查点。
  ///
  /// 停下来之后进度页那张卡片换成「继续」，续跑跳过已完成文件，停在半路的
  /// 那个文件从头重传。
  void pause() {
    final runId = _runId;
    if (runId == null || state.pausing || !state.running) return;
    state = state.copyWith(pausing: true, cancelling: false);
    _coordinator?.pause(runId);
    _service?.pause(runId);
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
