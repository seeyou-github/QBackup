import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/widgets/action_menu.dart';
import '../../../core/widgets/app_alert.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../domain/models/task.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../common/task_run.dart';
import '../../progress/application/task_queue_controller.dart';
import '../../tasks/application/task_run_result.dart';
import '../application/compress_task_runner.dart';

/// 压缩分类页：只列压缩任务，点条目进详情。
///
/// 卡片上的「执行」是详情页顶部那个按钮的快捷入口，**走同一条链路**：
/// 先按快照逐根比对，只处理有变动的文件夹，压完把快照落盘。所以在这里点
/// 执行和进详情页点执行，产出的包、留下的状态完全一致。
///
/// 「到底哪些文件夹变了」的逐行明细仍然只有详情页给得出（那里有整张表），
/// 卡片这边点完只在按钮下方写一句「执行中…」；跑到哪儿了、还剩多少，去进度页
/// 顶部那张卡上看（那里显示的是整条任务的总进度）。
class CompressTasksPage extends ConsumerWidget {
  const CompressTasksPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final tasksAsync = ref.watch(compressTasksProvider);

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
              icon: Icons.folder_zip_outlined,
              title: l10n.compressTasksEmptyTitle,
              body: l10n.compressTasksEmptyBody,
              actionLabel: l10n.newCompressTask,
              onAction: () => context.push('/compress/edit'),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            itemCount: tasks.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) =>
                _CompressTaskCard(task: tasks[index]),
          );
        },
      ),
    );
  }
}

class _CompressTaskCard extends ConsumerStatefulWidget {
  const _CompressTaskCard({required this.task});

  final Task task;

  @override
  ConsumerState<_CompressTaskCard> createState() => _CompressTaskCardState();
}

class _CompressTaskCardState extends ConsumerState<_CompressTaskCard> {
  bool _hovered = false;

  Task get task => widget.task;

  /// 执行整条压缩任务：口令门禁 → 入队；由队列保证同一时刻只跑一个任务。
  ///
  /// 这里刻意和详情页顶部「执行」用同一条链路（[runTaskFromCard] →
  /// [CompressTaskRunner]），不走老压缩管线：老管线按自己的口径把一级子文件夹
  /// 全压一遍，写的是另一份产物清单，压完再进详情页看到的还是「已变更」。
  Future<void> _run() async {
    await runTaskFromCard(ref, task, context: context);
  }

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteCompressTaskTitle),
        content: Text(l10n.deleteCompressTaskBody),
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
    if (confirmed != true) return;
    try {
      // 快照由 TaskService 在删除时一并清理，这里不用再单独删。
      await ref.read(taskServiceProvider).delete(task.id);
    } on AppError catch (error) {
      if (mounted) showAppAlert(context, l10n.saveFailed(error.code ?? ''));
    }
    // 删除后要失效上游：列表是 tasksProvider 的派生结果。
    ref.invalidate(tasksProvider);
  }

  Future<void> _openMenu(BuildContext buttonContext) async {
    final l10n = AppLocalizations.of(context)!;
    final box = buttonContext.findRenderObject() as RenderBox?;
    final anchor = menuAnchorBelow(box);
    final value = await showActionMenu<String>(
      context,
      actions: [
        MenuAction(
          value: 'edit',
          label: l10n.editCompressTask,
          icon: Icons.edit_outlined,
        ),
        MenuAction(
          value: 'delete',
          label: l10n.delete,
          icon: Icons.delete_outline,
          destructive: true,
        ),
      ],
      globalAnchor: anchor,
    );
    if (!mounted || value == null) return;
    switch (value) {
      case 'edit':
        context.push('/compress/edit', extra: task);
      case 'delete':
        await _delete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // 这里只订阅「谁在跑」：卡片不显示进度，进度在进度页顶部那张卡上。
    final runInfo = ref.watch(
      compressTaskRunnerProvider.select(
        (state) => (
          running: state.running,
          taskId: state.taskId,
          cancelling: state.cancelling,
        ),
      ),
    );
    final result = ref.watch(taskRunResultsProvider)[task.id];
    final runningThis = runInfo.running && runInfo.taskId == task.id;
    // 已入队但还在等前面的任务跑完：执行按钮改成「已在队列」并置灰。
    final queued = ref.watch(
      taskQueueProvider.select((queue) {
        final item = queue.itemOfTask(task.id);
        return item != null && item.status == TaskQueueStatus.waiting;
      }),
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('compress-task-card-${task.id}'),
          onTap: () {
            AppLogger.instance.info('ui', 'compressTask.open', {
              'taskId': task.id,
              'name': task.name,
            });
            // 进入详情页即清掉执行按钮下方的结果文字；详情页本身也会再清一次
            // （覆盖通过其它路由直接进入的情况）。
            ref.read(taskRunResultsProvider.notifier).clear(task.id);
            context.push('/compress/detail', extra: task);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            color: _hovered ? scheme.surfaceContainerHigh : Colors.transparent,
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
                            key: Key('compress-task-stop-${task.id}'),
                            style: _runButtonStyle,
                            // 点过停止就禁用：压缩包要等当前这个写完才停得下来，
                            // 再点一次不会有额外效果，只会让人以为没反应。
                            // 停止交给队列：它会停掉当前任务并接着跑下一个。
                            onPressed: runInfo.cancelling
                                ? null
                                : () => ref
                                      .read(taskQueueProvider.notifier)
                                      .cancelActive(),
                            child: Text(
                              runInfo.cancelling
                                  ? l10n.taskStopping
                                  : l10n.taskStop,
                            ),
                          )
                        else
                          FilledButton(
                            key: Key('compress-task-run-${task.id}'),
                            style: _runButtonStyle,
                            onPressed: queued ? null : _run,
                            child: Text(queued ? l10n.taskQueued : l10n.runNow),
                          ),
                        Builder(
                          builder: (buttonContext) => IconButton(
                            key: Key('compress-task-more-${task.id}'),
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
                    // 卡片上只留一句「执行中…」：进度条与百分比都在进度页顶部
                    // 那张卡上显示，列表不必跟着每一跳重画。
                    if (runningThis)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, right: 10),
                        child: Text(
                          l10n.taskRunning,
                          key: Key('compress-task-running-${task.id}'),
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    if (result != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2, right: 8),
                        child: RunResultLabel(
                          key: Key('compress-task-result-${task.id}'),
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
    );
  }
}

/// 「执行」按钮的统一样式：和同步页那个胶囊按钮一致。
ButtonStyle get _runButtonStyle => FilledButton.styleFrom(
  shape: const StadiumBorder(),
  padding: const EdgeInsets.symmetric(horizontal: 20),
  minimumSize: const Size(0, 34),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
);
