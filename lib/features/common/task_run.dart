import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format/byte_format.dart';
import '../../core/logging/app_logger.dart';
import '../../core/widgets/app_alert.dart';
import '../../domain/models/run_record.dart';
import '../../domain/security/zip_password.dart';
import '../../domain/models/task.dart';
import '../../l10n/generated/app_localizations.dart';
import '../compress_settings/presentation/password_prompt_dialog.dart';
import '../compress_tasks/application/compress_task_runner.dart';
import '../progress/application/run_controller.dart';
import '../tasks/application/task_run_result.dart';

/// 任务卡片上的「执行」：挡并发 → 过口令门禁 → 启动 → 把结论记回卡片。
///
/// 压缩与同步两张卡片用的是同一套流程，差别只有「压缩要口令」「续跑只有直连
/// 模式有」，所以收在这里，避免两边各写一份之后再走偏。
///
/// [latest] 是这条任务最近一次运行记录（续跑要它）；[allowResume] 为 true 且
/// 上次是 interrupted 时走 [RunController.resume]，否则一律新起一次运行。
///
/// 返回本次的结论；返回 null 表示这次点击根本没跑起来（被别的运行挡住、口令
/// 取消），调用方不要往卡片上写结果。
Future<TaskRunResult?> runTaskFromCard(
  BuildContext context,
  WidgetRef ref,
  Task task, {
  RunRecord? latest,
  bool allowResume = false,
}) async {
  if (!ensureRunIdle(context, ref, task)) return null;

  String? password;
  final compress = task.compress;
  if (task.mode == TransferMode.compress &&
      compress != null &&
      compress.hasEncryption) {
    final spec = compress.password;
    if (spec != null && spec.isValid) {
      password = await PasswordPromptDialog.show(
        context,
        ZipPasswordGate(spec: spec),
      );
      // 口令明文只在这次调用栈里活着：取消就当没点过。
      if (password == null) return null;
    }
  }
  if (!context.mounted) return null;

  final controller = ref.read(runControllerProvider.notifier);
  final results = ref.read(taskRunResultsProvider.notifier);
  // 新一次执行先把上一轮结论擦掉：运行中挂着「上次成功」会误导。
  results.clear(task.id);

  final resume =
      allowResume &&
      (latest?.status == RunStatus.interrupted ||
          latest?.status == RunStatus.paused);
  if (resume) {
    AppLogger.instance.info('ui', 'task.resume', {
      'taskId': task.id,
      'runId': latest!.id,
      'status': latest.status.name,
    });
    await controller.resume(task, latest, password: password);
  } else {
    AppLogger.instance.info('ui', 'task.run', {
      'taskId': task.id,
      'name': task.name,
      'mode': task.mode.name,
      'direction': task.direction.name,
      'encrypted': password != null,
    });
    await controller.start(task, password: password);
  }

  final outcome = resultOfRun(ref.read(runControllerProvider), task.id);
  if (outcome != null) results.record(task.id, outcome);
  return outcome;
}

/// 已有任务在运行时，再点「执行」不能静默丢弃。
///
/// 之前 `RunController.start` 在 `state.running` 为真时直接 return，界面上
/// 什么都没发生：任务列表没记录、目标目录没产物、日志里也查不到线索。
/// 现在至少弹个提示，并在日志里记下被谁挡住了。
///
/// **两条链路都要挡**：同步/直连走 [runControllerProvider]，压缩走
/// [compressTaskRunnerProvider]。以前只有压缩那边两边都查，于是压缩跑着的时候
/// 还能再起一个同步任务——两个运行同时写运行历史、抢同一条进度卡片。这里收
/// 成一个判断，两个页面共用。
bool ensureRunIdle(BuildContext context, WidgetRef ref, Task task) {
  final running = ref.read(runControllerProvider);
  if (running.running) {
    AppLogger.instance.warn('ui', 'task.run.blocked', {
      'taskId': task.id,
      'name': task.name,
      'runningTaskId': running.task?.id ?? '',
      'phase': running.progress?.phase.name ?? '',
    });
    final l10n = AppLocalizations.of(context)!;
    showAppAlert(context, l10n.taskAlreadyRunning, kind: AppAlertKind.warning);
    return false;
  }
  final compress = ref.read(compressTaskRunnerProvider);
  if (compress.busy) {
    AppLogger.instance.warn('ui', 'compressTask.runBlocked', {
      'taskId': task.id,
      'runningTaskId': compress.taskId ?? '',
    });
    final l10n = AppLocalizations.of(context)!;
    showAppAlert(context, l10n.taskAlreadyRunning, kind: AppAlertKind.warning);
    return false;
  }
  return true;
}

/// 把运行收尾后的状态收敛成卡片上的一句话结论。
///
/// 取消不算异常（用户自己按的停止），单独用灰色表达；其余非 success 一律按
/// 失败处理——「部分完成」「已中断」对用户来说都是「这次没跑成」。
///
/// 返回 null 表示这次点击根本没跑起来（例如被别的运行挡住），不留任何结论，
/// 免得把「没执行」误标成「执行失败」。
TaskRunResult? resultOfRun(RunViewState state, String taskId) {
  final record = state.record;
  if (record == null && state.errorCode == null) return null;
  // 记录不是这个任务的（被别的运行挡住时 state 里是别人的记录），别张冠李戴。
  if (record != null && record.taskId != taskId) return null;
  final cancelled =
      state.errorCode == 'run.cancelled' ||
      record?.status == RunStatus.cancelled;
  if (cancelled) {
    return TaskRunResult(
      outcome: TaskRunOutcome.cancelled,
      files: record?.doneFiles ?? 0,
      bytes: record?.doneBytes ?? 0,
    );
  }
  // 暂停不是失败：卡片上单独一句「已暂停」，点执行/继续可以接着跑。
  if (record?.status == RunStatus.paused) {
    return TaskRunResult(
      outcome: TaskRunOutcome.paused,
      files: record?.doneFiles ?? 0,
      bytes: record?.doneBytes ?? 0,
    );
  }
  final code = state.errorCode ?? record?.error?.code;
  final ok = state.errorCode == null && record?.status == RunStatus.success;
  return TaskRunResult(
    outcome: ok ? TaskRunOutcome.success : TaskRunOutcome.failure,
    files: record?.doneFiles ?? 0,
    bytes: record?.doneBytes ?? 0,
    code: ok ? null : (code ?? record?.status.name ?? 'run.failed'),
  );
}

/// 卡片上的执行结果：成功绿字、失败红字、取消灰字。
///
/// 失败只带错误码，不塞整段 message：卡片宽度有限，细节留给进度页与详情弹窗。
class RunResultLabel extends StatelessWidget {
  const RunResultLabel({super.key, required this.result});

  final TaskRunResult result;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final color = switch (result.outcome) {
      TaskRunOutcome.success => Colors.green.shade700,
      TaskRunOutcome.failure => theme.colorScheme.error,
      TaskRunOutcome.cancelled => theme.colorScheme.onSurfaceVariant,
      TaskRunOutcome.paused => theme.colorScheme.onSurfaceVariant,
    };
    final code = result.code ?? '';
    final text = switch (result.outcome) {
      TaskRunOutcome.success => _successText(l10n),
      TaskRunOutcome.failure =>
        code.isEmpty
            ? l10n.taskResultFailed
            : l10n.taskResultFailedWithCode(code),
      TaskRunOutcome.cancelled => l10n.taskResultCancelled,
      TaskRunOutcome.paused => l10n.taskResultPaused,
    };
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Tooltip(
        message: text,
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.end,
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 12,
            color: color,
          ),
        ),
      ),
    );
  }

  String _successText(AppLocalizations l10n) {
    final parts = <String>[l10n.taskResultSuccess];
    if (result.files > 0) parts.add(l10n.taskResultFiles(result.files));
    if (result.bytes > 0) parts.add(formatBytes(result.bytes));
    // 计划里一个文件都没有 = 源和目标已经一致，说「成功」太含糊。
    return parts.length == 1 ? l10n.taskResultUpToDate : parts.join(' · ');
  }
}
