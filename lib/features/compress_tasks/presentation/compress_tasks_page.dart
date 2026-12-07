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
import '../../common/zip_password_gate.dart';
import '../../tasks/application/task_run_result.dart';
import '../application/compress_task_runner.dart';

/// 压缩分类页：只列压缩任务，点条目进详情。
///
/// 卡片上的「执行」是详情页顶部那个按钮的快捷入口，**走同一条链路**：
/// 先按快照逐根比对，只处理有变动的文件夹，压完把快照落盘。所以在这里点
/// 执行和进详情页点执行，产出的包、留下的状态完全一致。
///
/// 「到底哪些文件夹变了」的逐行明细仍然只有详情页给得出（那里有整张表），
/// 卡片这边点完就地报进度与结论，不必先逼人进详情页。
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
            itemBuilder: (context, index) => _CompressTaskCard(
              task: tasks[index],
              tasks: tasks,
              index: index,
            ),
          );
        },
      ),
    );
  }
}

class _CompressTaskCard extends ConsumerStatefulWidget {
  const _CompressTaskCard({
    required this.task,
    required this.tasks,
    required this.index,
  });

  final Task task;
  final List<Task> tasks;
  final int index;

  @override
  ConsumerState<_CompressTaskCard> createState() => _CompressTaskCardState();
}

class _CompressTaskCardState extends ConsumerState<_CompressTaskCard> {
  bool _hovered = false;

  Task get task => widget.task;

  /// 执行整条压缩任务：挡并发 → 比对 → 只在真有加密变动时过口令 → 压变动的行。
  ///
  /// 这里刻意和详情页顶部「执行」用同一条链路（[CompressTaskRunner]），
  /// 不走老压缩管线：老管线按自己的口径把一级子文件夹全压一遍，写的是另一
  /// 份产物清单，压完再进详情页看到的还是「已变更」。
  Future<void> _run() async {
    if (!_ensureIdle()) return;
    await ref
        .read(compressTaskRunnerProvider.notifier)
        .run(
          task,
          // 口令框不在开跑时弹：执行器扫完、确认有加密产物要重建才会调这个回调。
          requestPassword: () async {
            if (!mounted) return null;
            final grant = await requestZipPassword(context, task);
            if (!grant.granted || !mounted) return null;
            return grant.password;
          },
        );
  }

  /// 已经有任务在跑时再点「执行」不能静默丢弃。
  ///
  /// 两个来源都要挡：同步/直连的运行（[ensureRunIdle]），以及另一个压缩
  /// 任务（同一个压缩执行器同时只能跑一条）。
  bool _ensureIdle() {
    if (!ensureRunIdle(context, ref, task)) return false;
    if (!ref.read(compressTaskRunnerProvider).busy) return true;
    AppLogger.instance.warn('ui', 'compressTask.runBlocked', {
      'taskId': task.id,
      'runningTaskId': ref.read(compressTaskRunnerProvider).taskId ?? '',
    });
    showAppAlert(
      context,
      AppLocalizations.of(context)!.taskAlreadyRunning,
      kind: AppAlertKind.warning,
    );
    return false;
  }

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
      await ref.read(taskServiceProvider).delete(task.id);
      final store = await ref.read(compressTaskSnapshotStoreProvider.future);
      await store.delete(task.id);
    } on AppError catch (error) {
      if (mounted) showAppAlert(context, l10n.saveFailed(error.code ?? ''));
    }
    // 置顶/删除都要失效上游：列表是 tasksProvider 的派生结果。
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
          value: 'pin',
          label: l10n.pinTask,
          icon: Icons.vertical_align_top,
          enabled: widget.index > 0,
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
      case 'pin':
        await _pin();
      case 'delete':
        await _delete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // 同同步页：这里只订阅「谁在跑」，不订阅进度本身，列表不会因为别处进度跳一下
    // 就整列重画。运行中的百分比由下面那个小的 Consumer 单独订阅。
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
                            onPressed: runInfo.cancelling
                                ? null
                                : () => ref
                                      .read(compressTaskRunnerProvider.notifier)
                                      .cancel(),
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
                            onPressed: _run,
                            child: Text(l10n.runNow),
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
                    // 进度与结论都贴在「执行」按钮正下方：点完不用切页就知道跑到
                    // 哪儿了、成没成。
                    if (runningThis)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, right: 10),
                        child: _RunProgress(taskId: task.id),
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

/// 卡片上的实时进度：一条细进度条 + 百分比。
///
/// 单独一个 Consumer：只有真正在跑的那条任务会订阅进度，别的卡片不跟着重建。
class _RunProgress extends ConsumerWidget {
  const _RunProgress({required this.taskId});

  final String taskId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final progress = ref.watch(
      compressTaskRunnerProvider.select((state) => state.progress),
    );
    final fraction = progress ?? 0;
    final percent = (fraction * 100).round();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 96,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: fraction > 0 ? fraction.clamp(0.0, 1.0) : null,
              minHeight: 4,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '$percent%',
          key: Key('compress-task-percent-$taskId'),
          style: theme.textTheme.labelSmall,
        ),
      ],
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
