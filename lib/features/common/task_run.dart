import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format/byte_format.dart';
import '../../core/logging/app_logger.dart';
import '../../core/navigation/root_navigator.dart';
import '../../domain/models/run_record.dart';
import '../../domain/models/task.dart';
import '../../l10n/generated/app_localizations.dart';
import '../progress/application/task_queue_controller.dart';
import '../progress/application/run_controller.dart';
import '../tasks/application/task_run_result.dart';
import 'zip_password_gate.dart';

/// 任务卡片上的「执行」：入队；由队列保证一次只跑一个。
///
/// 压缩与同步两张卡片用同一套流程，差别只有「压缩要口令」「续跑只有直连
/// 模式有」，所以收在这里，避免两边各写一遍之后再走偏。
///
/// 加密压缩任务（配置了压缩密码）分两种情况拿口令：
/// - 队列里已有任务在跑 / 暂停（这条要进等待区）：入队前先弹口令框，取消就
///   不排队；校验通过后把口令带进队列项，轮到它执行时直接取用、不再弹框。
/// - 队列空闲（点下去立即开始）：不提前打扰，保留原来的按需逻辑——先扫描
///   比对，确实有加密产物要重建时才由执行器经根导航器弹口令框。
///
/// [latest] 是这条任务最近一次运行记录（续跑要它）；[allowResume] 为 true 且
/// 上次是 interrupted / paused 时入队一个「继续」，否则一律新起一次运行。
///
/// 返回本次的结论；返回 null 表示这次点击没有进入队列（用户取消口令框、
/// 同一任务已在队列里）或者等待期间被从队列里取消。队列里排在前面时会等
/// 前面的任务跑完才返回。
Future<TaskRunResult?> runTaskFromCard(
  WidgetRef ref,
  Task task, {
  BuildContext? context,
  RunRecord? latest,
  bool allowResume = false,
}) async {
  final submission = await _submitTask(
    ref,
    task,
    context: context,
    latest: latest,
    allowResume: allowResume,
  );
  return submission.done;
}

/// 入队后立即返回，不等任务跑完：差异页入队完就要跳进度页，不能卡在这里。
///
/// 有口令框时等口令校验通过并完成入队才返回 true；用户取消返回 false，
/// 调用方据此留在当前页、不要跳到进度页。
Future<bool> enqueueTaskFromCard(
  WidgetRef ref,
  Task task, {
  BuildContext? context,
  RunRecord? latest,
  bool allowResume = false,
}) async {
  final submission = await _submitTask(
    ref,
    task,
    context: context,
    latest: latest,
    allowResume: allowResume,
  );
  final done = submission.done;
  if (done == null) return false;
  unawaited(done);
  return true;
}

/// 口令 + 入队。返回的 [done] 为空表示用户取消了口令框、没有入队。
Future<({Future<TaskRunResult?>? done})> _submitTask(
  WidgetRef ref,
  Task task, {
  BuildContext? context,
  RunRecord? latest,
  bool allowResume = false,
}) async {
  final queue = ref.read(taskQueueProvider.notifier);
  Future<String?> Function()? requestPassword;
  if (task.mode == TransferMode.compress) {
    // 队列里已有任务（运行中或暂停占着队首）：这条要先进等待区，配置了压缩
    // 密码就先弹口令框，取消就不排队。队列空闲时会立即开始，不提前问——
    // 保留按需逻辑，等扫描比对确认真有加密产物要重建时再由执行器弹框。
    final queueBusy = ref.read(taskQueueProvider).hasActive;
    if ((task.compress?.hasEncryption ?? false) && queueBusy) {
      final host = context ?? rootNavigatorKey.currentContext;
      if (host == null || !host.mounted) return (done: null);
      final grant = await requestZipPassword(host, task);
      if (!grant.granted) return (done: null);
      final queuePassword = grant.password;
      // 口令已经在入队前问过：轮到它时直接拿这份，不再弹第二次框。
      requestPassword = () async => queuePassword;
    } else {
      // 立即执行：需要口令时再经根导航器弹框（不依赖发起页面的生命周期）。
      requestPassword = () => _askZipPassword(task);
    }
  }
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
    return (
      done: queue.enqueueResume(task, latest, requestPassword: requestPassword),
    );
  }
  AppLogger.instance.info('ui', 'task.run', {
    'taskId': task.id,
    'name': task.name,
    'mode': task.mode.name,
    'direction': task.direction.name,
    'encrypted': task.compress?.hasEncryption ?? false,
  });
  return (done: queue.enqueue(task, requestPassword: requestPassword));
}

/// 按需弹口令框：用根导航器的 context，不依赖发起页面的生命周期。
Future<String?> _askZipPassword(Task task) async {
  final context = rootNavigatorKey.currentContext;
  if (context == null || !context.mounted) return null;
  final grant = await requestZipPassword(context, task);
  return grant.granted ? grant.password : null;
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
