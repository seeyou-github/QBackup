import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/widgets/action_menu.dart';
import '../../../core/widgets/app_alert.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../domain/models/run_record.dart';
import '../../../domain/models/task.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../common/task_run.dart';
import '../../progress/application/run_controller.dart';
import '../../progress/application/task_queue_controller.dart';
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
            itemBuilder: (context, index) => _TaskCard(task: tasks[index]),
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
  const _TaskCard({required this.task});

  final Task task;

  @override
  ConsumerState<_TaskCard> createState() => _TaskCardState();
}

class _TaskCardState extends ConsumerState<_TaskCard> {
  bool _hovered = false;

  Task get task => widget.task;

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
      if (mounted) showAppAlert(context, l10n.saveFailed(error.code ?? ''));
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
    // 进入任务详情（差异页）即清掉执行按钮下方的结果提示文字。
    ref.read(taskRunResultsProvider.notifier).clear(task.id);
    context.push('/tasks/diff', extra: task);
  }

  void _onMenuSelected(String value) {
    switch (value) {
      case 'diff':
        _openDiff();
      case 'edit':
        context.push('/tasks/edit', extra: task);
      case 'delete':
        _delete();
    }
  }

  Future<void> _openMenu(BuildContext buttonContext) async {
    final l10n = AppLocalizations.of(context)!;
    final box = buttonContext.findRenderObject() as RenderBox?;
    final anchor = menuAnchorBelow(box);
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
        value: 'delete',
        label: l10n.deleteTask,
        icon: Icons.delete_outline,
        destructive: true,
      ),
    ];
    final value = await showActionMenu<String>(
      context,
      actions: actions,
      globalAnchor: anchor,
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
    // 已经交给队列、但还没轮到执行（前面有任务在跑）：按钮显示「已在队列」
    // 并置灰。正在跑时上面那条分支已经换成「停止」；跑完出队后恢复原按钮。
    final queued = ref.watch(
      taskQueueProvider.select((queue) {
        final item = queue.itemOfTask(task.id);
        return item != null && item.status == TaskQueueStatus.waiting;
      }),
    );
    // 中断与暂停都能「继续」：直连走检查点续跑。压缩任务在压缩分类里、走
    // 自己的执行器，这一页不出现。
    final interrupted =
        !runningThis &&
        task.mode == TransferMode.direct &&
        (latest?.status == RunStatus.interrupted ||
            latest?.status == RunStatus.paused);

    /// 执行/继续：挡并发、过口令门禁、启动、记录结论——都在 runTaskFromCard 里。
    ///
    /// 唯一的差别是同步任务支持「继续」上次中断的运行，压缩没有续跑能力。
    Future<void> run() async {
      final outcome = await runTaskFromCard(
        ref,
        task,
        context: context,
        latest: latest,
        allowResume: interrupted,
      );
      if (outcome == null || !context.mounted) return;
      // 队列可能已经接着跑下一条任务了：运行态不是这条任务的就不要拿它做
      // 清单补救（否则会把别人的错误码弹到这张卡片上）。
      if (ref.read(runControllerProvider).record?.taskId != task.id) return;
      // 「文件都传完了、只有校验清单没写进去」要当场问一句：用户看到的是
      // 「部分成功」，不解释清楚会以为文件没备份上，重跑一次又要重传一遍。
      await ManifestRetryDialog.showIfNeeded(context, ref);
      // 补写清单成功会把记录改回 success，卡片上的结论也得跟着变绿。
      if (!context.mounted) return;
      final fixed = resultOfRun(ref.read(runControllerProvider), task.id);
      if (fixed != null) {
        ref.read(taskRunResultsProvider.notifier).record(task.id, fixed);
      }
      // 不自动跳转进度页：用户点执行往往还要接着点别的任务，被强行带走很烦。
      // 进度页在左侧导航里，需要看时自己切过去。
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
                            FilledButton.tonal(
                              key: Key('task-stop-${task.id}'),
                              style: _runningButtonStyle,
                              onPressed: () {
                                AppLogger.instance.info('ui', 'task.stop', {
                                  'taskId': task.id,
                                  'runId': runInfo.recordId ?? '',
                                });
                                ref
                                    .read(taskQueueProvider.notifier)
                                    .cancelActive();
                              },
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.stop, size: 16),
                                  const SizedBox(width: 6),
                                  Text(l10n.taskStop),
                                ],
                              ),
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
                              onPressed: queued ? null : run,
                              child: Text(
                                queued
                                    ? l10n.taskQueued
                                    : (interrupted
                                          ? l10n.resumeRun
                                          : l10n.runNow),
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
                      // 卡片上只留一句「执行中…」：进度条、百分比、网速与剩余
                      // 时间都在进度页顶部那张卡上（那里显示的是整条任务的总进度）。
                      if (runningThis)
                        Padding(
                          padding: const EdgeInsets.only(top: 6, right: 10),
                          child: Text(
                            l10n.taskRunning,
                            key: Key('task-running-${task.id}'),
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      // 执行结果贴在「执行」按钮正下方：用户点完不用切页就知道结果。
                      if (result != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2, right: 8),
                          child: RunResultLabel(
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

/// 运行中「停止」按钮的样式：和「执行」那个胶囊按钮同尺寸，只是底色淡一档。
ButtonStyle get _runningButtonStyle => FilledButton.styleFrom(
  shape: const StadiumBorder(),
  padding: const EdgeInsets.symmetric(horizontal: 16),
  minimumSize: const Size(0, 34),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
);
