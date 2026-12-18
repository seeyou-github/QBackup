import '../../../domain/models/run_record.dart';
import '../../../domain/models/transfer_task.dart';
import '../../../l10n/generated/app_localizations.dart';

String phaseLabel(AppLocalizations l10n, RunPhase phase) => switch (phase) {
  RunPhase.idle => l10n.runPhaseIdle,
  RunPhase.preflight => l10n.runPhasePreflight,
  RunPhase.scan => l10n.runPhaseScan,
  RunPhase.plan => l10n.runPhasePlan,
  RunPhase.compress => l10n.runPhaseCompress,
  RunPhase.transfer => l10n.runPhaseTransfer,
  RunPhase.verify => l10n.runPhaseVerify,
  RunPhase.finalize => l10n.runPhaseFinalize,
};

String statusLabel(AppLocalizations l10n, RunStatus status) => switch (status) {
  RunStatus.pending => l10n.runStatusPending,
  RunStatus.running => l10n.runStatusRunning,
  RunStatus.success => l10n.runStatusSuccess,
  RunStatus.partial => l10n.runStatusPartial,
  RunStatus.failed => l10n.runStatusFailed,
  RunStatus.cancelled => l10n.runStatusCancelled,
  RunStatus.paused => l10n.runStatusPaused,
  RunStatus.interrupted => l10n.runStatusInterrupted,
};

/// 传输任务的状态文案；沿用运行记录那一套（成功/部分完成/失败/已取消/已中断）。
///
/// 只有「运行中」分方向：下载写「下载中」、上传写「上传中」，其余状态两边一样。
String transferStatusLabel(
  AppLocalizations l10n,
  TransferTaskStatus status, {
  required bool upload,
}) => switch (status) {
  TransferTaskStatus.queued => l10n.queueWaiting,
  TransferTaskStatus.running =>
    upload ? l10n.uploadStatusRunning : l10n.downloadStatusRunning,
  TransferTaskStatus.success => l10n.runStatusSuccess,
  TransferTaskStatus.partial => l10n.runStatusPartial,
  TransferTaskStatus.failed => l10n.runStatusFailed,
  TransferTaskStatus.cancelled => l10n.runStatusCancelled,
  TransferTaskStatus.paused => l10n.runStatusPaused,
  TransferTaskStatus.interrupted => l10n.runStatusInterrupted,
};

/// mm:ss（超过一小时显示 h:mm:ss）。
String formatDuration(Duration duration) {
  final totalSeconds = duration.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}
