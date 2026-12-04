import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/format/byte_format.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/widgets/action_menu.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../domain/models/run_record.dart';
import '../../../domain/models/task.dart';
import '../../../domain/security/zip_password.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../compress_settings/presentation/password_prompt_dialog.dart';
import '../../progress/application/run_controller.dart';
import '../../progress/presentation/manifest_retry_dialog.dart';
import '../application/task_run_result.dart';

class TasksPage extends ConsumerWidget {
  const TasksPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    // 压缩任务在「压缩」分类里，这里只列同步任务。
    final tasksAsync = ref.watch(syncTasksProvider);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: tasksAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => EmptyState(
          icon: Icons.error_outline,
          title: l10n.loadFailed,
          body: switch (error) {
            AppError(:final summary) => summary,
            _ => error.toString(),
          },
          actionLabel: l10n.retry,
          onAction: () => ref.invalidate(tasksProvider),
        ),
        data: (tasks) {
          if (tasks.isEmpty) {
            return EmptyState(
              icon: Icons.checklist_outlined,
              title: l10n.tasksEmptyTitle,
              body: l10n.tasksEmptyBody,
              actionLabel: l10n.newTask,
              onAction: () => context.push('/tasks/edit'),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            itemCount: tasks.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) =>
                _TaskCard(task: tasks[index], tasks: tasks, index: index),
          );
        },
      ),
    );
  }
}

/// 任务卡片：只有标题与描述两行，右侧是「执行」和竖排三点的更多菜单。
///
/// 标签（方向/模式）与「状态 · 时间」都拿掉了：那些信息在任务详情与进度页
/// 里更完整，列表上只留用户扫一眼就能分辨的标题。菜单入口也从「右键/长按
/// 整张卡片」改成卡片右侧的显式按钮——长按在桌面端不好发现，右键更不直观。
class _TaskCard extends ConsumerStatefulWidget {
  const _TaskCard({
    required this.task,
    required this.tasks,
    required this.index,
  });

  final Task task;
  final List<Task> tasks;

  /// 在当前列表里的位置，用来判断「置顶」是否还有意义。
  final int index;

  @override
  ConsumerState<_TaskCard> createState() => _TaskCardState();
}

class _TaskCardState extends ConsumerState<_TaskCard> {
  bool _hovered = false;

  Task get task => widget.task;

  Future<void> _pin() async {
    final others = widget.tasks
        .map((item) => item.id)
        .where((id) => id != task.id)
        .toList();
    await ref.read(taskServiceProvider).reorder([task.id, ...others]);
    ref.invalidate(tasksProvider);
  }

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteTaskTitle),
        content: Text(l10n.deleteTaskBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    try {
      await ref.read(taskServiceProvider).delete(task.id);
    } on AppError catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.saveFailed(error.code ?? ''))),
        );
      }
    }
    ref.invalidate(tasksProvider);
  }

  /// 点卡片空白区 = 看差异。
  ///
  /// 「检测差异」原来只藏在右侧三点菜单里，用户要先点开菜单才知道有这个入口；
  /// 卡片本体没有别的用途，直接做成差异页入口更顺手。执行/更多按钮各自吃掉
  /// 自己的点击事件，不会顺带把用户带到差异页。
  void _openDiff() {
    AppLogger.instance.info('ui', 'task.diff', {
      'taskId': task.id,
      'name': task.name,
    });
    context.push('/tasks/diff', extra: task);
  }

  void _onMenuSelected(String value) {
    switch (value) {
      case 'diff':
        _openDiff();
      case 'edit':
        context.push('/tasks/edit', extra: task);
      case 'pin':
        _pin();
      case 'delete':
        _delete();
    }
  }

  Future<void> _openMenu(BuildContext buttonContext) async {
    final l10n = AppLocalizations.of(context)!;
    final box = buttonContext.findRenderObject() as RenderBox?;
    final anchor = box == null || !box.hasSize
        ? null
        : box.localToGlobal(Offset(box.size.width, box.size.height));
    final actions = <MenuAction<String>>[
      MenuAction(
        value: 'diff',
        label: l10n.detectChanges,
        icon: Icons.compare_arrows,
      ),
      MenuAction(
        value: 'edit',
        label: l10n.editTask,
        icon: Icons.edit_outlined,
      ),
      MenuAction(
        value: 'pin',
        label: l10n.pinTask,
        icon: Icons.vertical_align_top,
        // 已经在第一条时置顶是空操作，直接置灰。
        enabled: widget.index > 0,
      ),
      MenuAction(
        value: 'delete',
        label: l10n.deleteTask,
        icon: Icons.delete_outline,
        destructive: true,
      ),
    ];
    final value = await showActionMenu<String>(
      context,
      actions: actions,
      globalPosition: anchor,
    );
    if (value != null && mounted) _onMenuSelected(value);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // 只订阅「谁在跑」，不订阅进度本身：任务列表不该因为别处进度跳一下就
    // 整列重画。运行中的百分比由下面那个小的 Consumer 单独订阅。
    final runInfo = ref.watch(
      runControllerProvider.select(
        (state) => (
          running: state.running,
          taskId: state.task?.id,
          recordId: state.record?.id,
        ),
      ),
    );
    final latestAsync = ref.watch(latestRunProvider(task.id));
    final latest = switch (latestAsync) {
      AsyncData(:final value) => value,
      _ => null,
    };
    final result = ref.watch(taskRunResultsProvider)[task.id];
    final runningThis = runInfo.running && runInfo.taskId == task.id;
    // 压缩运行没有续跑能力（续跑走的是直连服务），别给「继续」按钮。
    final interrupted =
        !runningThis &&
        latest?.status == RunStatus.interrupted &&
        task.mode == TransferMode.direct;

    /// 执行/继续：加密任务先过口令门禁。
    ///
    /// 口令明文只在本次调用栈里活着，校验通过后直接交给 RunController 去加密，
    /// 既不落盘也不进任何缓存；用户取消就当没点过。
    Future<void> run() async {
      if (!_ensureIdle(context, l10n, ref, task)) return;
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
          if (password == null || !mounted) return;
        }
      }
      if (!mounted) return;
      final controller = ref.read(runControllerProvider.notifier);
      final results = ref.read(taskRunResultsProvider.notifier);
      // 新一次执行先把上一轮结论擦掉：运行中挂着「上次成功」会误导。
      results.clear(task.id);
      if (interrupted) {
        AppLogger.instance.info('ui', 'task.resume', {
          'taskId': task.id,
          'runId': latest?.id ?? '',
        });
        await controller.resume(task, latest!);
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
      if (!mounted) return;
      final outcome = _resultOf(ref.read(runControllerProvider), task.id);
      if (outcome != null) results.record(task.id, outcome);
      // 不自动跳转进度页：用户点执行往往还要接着点别的任务，被强行带走很烦。
      // 进度页在左侧导航里，需要看时自己切过去。
      //
      // 但「文件都传完了、只有校验清单没写进去」要当场问一句：用户看到的
      // 是「部分成功」，不解释清楚会以为文件没备份上，重跑一次又要重传一遍。
      if (!context.mounted) return;
      await ManifestRetryDialog.showIfNeeded(context, ref);
      // 补写清单成功会把记录改回 success，卡片上的结论也得跟着变绿。
      if (!mounted) return;
      final fixed = _resultOf(ref.read(runControllerProvider), task.id);
      if (fixed != null) results.record(task.id, fixed);
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: AnimatedContainer(
          key: Key('task-card-${task.id}'),
          duration: const Duration(milliseconds: 120),
          color: _hovered ? scheme.surfaceContainerHigh : Colors.transparent,
          child: InkWell(
            key: Key('task-open-${task.id}'),
            onTap: _openDiff,
            // 悬停底色由外层 AnimatedContainer 负责，这里只要水波。
            hoverColor: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 6, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          task.name,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (task.description.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            task.description,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (runningThis)
                            Consumer(
                              builder: (context, ref, _) {
                                final fraction = ref.watch(
                                  runControllerProvider.select(
                                    (state) => state.progress?.fraction ?? 0,
                                  ),
                                );
                                return _RunningButton(
                                  key: Key('task-stop-${task.id}'),
                                  fraction: fraction,
                                  label: l10n.taskStop,
                                  onPressed: () {
                                    AppLogger.instance.info('ui', 'task.stop', {
                                      'taskId': task.id,
                                      'runId': runInfo.recordId ?? '',
                                    });
                                    ref
                                        .read(runControllerProvider.notifier)
                                        .cancel();
                                  },
                                );
                              },
                            )
                          else
                            FilledButton(
                              key: Key('task-run-${task.id}'),
                              style: FilledButton.styleFrom(
                                shape: const StadiumBorder(),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 20,
                                ),
                                minimumSize: const Size(0, 34),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                textStyle: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              onPressed: run,
                              child: Text(
                                interrupted ? l10n.resumeRun : l10n.runNow,
                              ),
                            ),
                          Builder(
                            builder: (buttonContext) => IconButton(
                              key: Key('task-more-${task.id}'),
                              tooltip: l10n.taskMore,
                              icon: const Icon(Icons.more_vert),
                              iconSize: 20,
                              visualDensity: VisualDensity.compact,
                              color: scheme.onSurfaceVariant,
                              onPressed: () => _openMenu(buttonContext),
                            ),
                          ),
                        ],
                      ),
                      // 执行结果贴在「执行」按钮正下方：用户点完不用切页就知道结果。
                      if (result != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2, right: 8),
                          child: _RunResultLabel(
                            key: Key('task-result-${task.id}'),
                            result: result,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 把运行收尾后的状态收敛成卡片上的一句话结论。
///
/// 取消不算异常（用户自己按的停止），单独用灰色表达；其余非 success 一律按
/// 失败处理——「部分完成」「已中断」对用户来说都是「这次没跑成」。
///
/// 返回 null 表示这次点击根本没跑起来（例如被别的运行挡住），不留任何结论，
/// 免得把「没执行」误标成「执行失败」。
TaskRunResult? _resultOf(RunViewState state, String taskId) {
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
class _RunResultLabel extends StatelessWidget {
  const _RunResultLabel({super.key, required this.result});

  final TaskRunResult result;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final color = switch (result.outcome) {
      TaskRunOutcome.success => Colors.green.shade700,
      TaskRunOutcome.failure => theme.colorScheme.error,
      TaskRunOutcome.cancelled => theme.colorScheme.onSurfaceVariant,
    };
    final code = result.code ?? '';
    final text = switch (result.outcome) {
      TaskRunOutcome.success => _successText(l10n),
      TaskRunOutcome.failure =>
        code.isEmpty
            ? l10n.taskResultFailed
            : l10n.taskResultFailedWithCode(code),
      TaskRunOutcome.cancelled => l10n.taskResultCancelled,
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

/// 运行中的「执行」按钮：环形进度 + 停止。
///
/// 之前运行中仍然显示「执行」，点下去只弹一句「已有任务在运行」——按钮本身
/// 就是死路。现在它变成任务自己的停止入口，环上的进度也顺带说明在跑什么。
class _RunningButton extends StatelessWidget {
  const _RunningButton({
    super.key,
    required this.fraction,
    required this.label,
    required this.onPressed,
  });

  final double fraction;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FilledButton.tonal(
      style: FilledButton.styleFrom(
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        minimumSize: const Size(0, 34),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              value: fraction > 0 ? fraction.clamp(0.0, 1.0) : null,
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(width: 8),
          Text(label),
        ],
      ),
    );
  }
}

/// 已有任务在运行时，再点「执行」不能静默丢弃。
///
/// 之前 `RunController.start` 在 `state.running` 为真时直接 return，界面上
/// 什么都没发生：任务列表没记录、目标目录没产物、日志里也查不到线索。
/// 现在至少弹个提示，并在日志里记下被谁挡住了。
bool _ensureIdle(
  BuildContext context,
  AppLocalizations l10n,
  WidgetRef ref,
  Task task,
) {
  final state = ref.read(runControllerProvider);
  if (!state.running) return true;
  AppLogger.instance.warn('ui', 'task.run.blocked', {
    'taskId': task.id,
    'name': task.name,
    'runningTaskId': state.task?.id ?? '',
    'phase': state.progress?.phase.name ?? '',
  });
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(l10n.taskAlreadyRunning)));
  return false;
}
