import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../data/services/direct_run_service.dart';
import '../../../domain/models/run_record.dart';
import '../../../domain/models/task.dart';
import '../../../domain/run/progress.dart';
import '../../../platform/foreground_service.dart';

/// 进度页日志：阶段切换或单文件结果。
class RunLogEvent {
  const RunLogEvent.phase(RunPhase this.phase) : path = null, ok = true;

  const RunLogEvent.file(String this.path, this.ok) : phase = null;

  final RunPhase? phase;
  final String? path;
  final bool ok;
}

class RunViewState {
  const RunViewState({
    this.task,
    this.record,
    this.progress,
    this.log = const [],
    this.running = false,
    this.errorCode,
  });

  final Task? task;
  final RunRecord? record;
  final RunProgress? progress;
  final List<RunLogEvent> log;
  final bool running;
  final String? errorCode;

  RunViewState copyWith({
    Task? task,
    RunRecord? record,
    RunProgress? progress,
    List<RunLogEvent>? log,
    bool? running,
    String? errorCode,
  }) => RunViewState(
    task: task ?? this.task,
    record: record ?? this.record,
    progress: progress ?? this.progress,
    log: log ?? this.log,
    running: running ?? this.running,
    errorCode: errorCode ?? this.errorCode,
  );
}

final runControllerProvider = NotifierProvider<RunController, RunViewState>(
  RunController.new,
);

/// 直连运行的 UI 侧控制器：持有进行中的服务实例以支持取消，
/// 并把阶段/文件事件转为进度页日志。
class RunController extends Notifier<RunViewState> {
  DirectRunService? _service;
  final ForegroundService _foreground = ForegroundService();
  String? _runId;
  RunPhase? _lastPhase;

  @override
  RunViewState build() => const RunViewState();

  Future<void> start(Task task) async {
    if (state.running) return;
    final service = _buildService();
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
    final service = _buildService();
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

  DirectRunService _buildService() => DirectRunService(
    service: ref.read(remoteServiceProvider),
    remotes: ref.read(remoteRepositoryProvider),
    tasks: ref.read(taskRepositoryProvider),
    runs: ref.read(runRepositoryProvider),
    delete: ref.read(webdavRemoteServiceProvider).delete,
  );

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
      state = state.copyWith(record: record, running: false);
    } on AppError catch (error) {
      final record = await ref.read(runRepositoryProvider).find(runId);
      state = state.copyWith(
        record: record,
        running: false,
        errorCode: error.code,
      );
    } finally {
      _service = null;
      _runId = null;
      _foreground.onCancel(null);
      await _foreground.stop();
      ref.invalidate(latestRunProvider(task.id));
      ref.invalidate(runHistoryProvider);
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
    final service = _service;
    final runId = _runId;
    if (service == null || runId == null) return;
    service.cancel(runId);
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
