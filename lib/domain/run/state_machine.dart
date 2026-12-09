import '../models/run_record.dart';
import '../models/task.dart';

/// 运行状态机（设计文档 §6.1）：只负责阶段/状态转移，不做 IO。
///
/// ```
/// idle → preflight → scan → plan → transfer → verify → finalize
/// any → failed / cancelled / paused
/// paused → (resume) scan… | (abandon) cancelled
/// running → interrupted → (resume) scan… | (abandon) cancelled
/// ```
class RunStateMachine {
  RunStateMachine({
    this.status = RunStatus.pending,
    this.phase = RunPhase.idle,
  });

  RunStatus status;
  RunPhase phase;

  bool get isTerminal =>
      status == RunStatus.success ||
      status == RunStatus.partial ||
      status == RunStatus.failed ||
      status == RunStatus.cancelled;

  void start() {
    _expectPhase(RunPhase.idle);
    status = RunStatus.running;
    phase = RunPhase.preflight;
  }

  void preflightOk() {
    _expectPhase(RunPhase.preflight);
    phase = RunPhase.scan;
  }

  void scanOk() {
    _expectPhase(RunPhase.scan);
    phase = RunPhase.plan;
  }

  /// 无变更直接进入 finalize（设计文档 §6.1）。
  void planOk({required bool hasChanges, required TransferMode mode}) {
    _expectPhase(RunPhase.plan);
    if (!hasChanges) {
      phase = RunPhase.finalize;
    } else {
      phase = mode == TransferMode.compress
          ? RunPhase.compress
          : RunPhase.transfer;
    }
  }

  void compressOk() {
    _expectPhase(RunPhase.compress);
    phase = RunPhase.transfer;
  }

  void transferOk() {
    _expectPhase(RunPhase.transfer);
    phase = RunPhase.verify;
  }

  void verifyOk() {
    _expectPhase(RunPhase.verify);
    phase = RunPhase.finalize;
  }

  void finish({required bool partial}) {
    _expectPhase(RunPhase.finalize);
    status = partial ? RunStatus.partial : RunStatus.success;
  }

  void fail() {
    if (isTerminal) return;
    status = RunStatus.failed;
  }

  void cancel() {
    if (isTerminal) return;
    status = RunStatus.cancelled;
  }

  /// 用户暂停：保留检查点与当前阶段，界面据此给「继续」。
  void pause() {
    if (isTerminal) return;
    status = RunStatus.paused;
  }

  void appKilled() {
    if (status != RunStatus.running) return;
    status = RunStatus.interrupted;
  }

  void resume() {
    if (status != RunStatus.interrupted && status != RunStatus.paused) {
      throw StateError('Cannot resume from ${status.name}');
    }
    status = RunStatus.running;
    phase = RunPhase.scan;
  }

  void abandon() {
    if (status != RunStatus.interrupted && status != RunStatus.paused) {
      throw StateError('Cannot abandon from ${status.name}');
    }
    status = RunStatus.cancelled;
  }

  void _expectPhase(RunPhase expected) {
    if (phase != expected) {
      throw StateError('Expected phase ${expected.name}, got ${phase.name}');
    }
  }
}
