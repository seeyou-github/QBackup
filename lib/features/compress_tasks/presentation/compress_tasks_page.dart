import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/widgets/action_menu.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../domain/models/task.dart';
import '../../../l10n/generated/app_localizations.dart';

/// 压缩分类页：只列压缩任务，点条目进详情。
///
/// 列表上刻意没有「执行」按钮——压缩要看「哪些文件夹变了」才决定压什么，
/// 直接跑一遍等于把用户当瞎子。执行入口在详情页顶部。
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
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.saveFailed(error.code ?? ''))),
        );
      }
    }
    // 置顶/删除都要失效上游：列表是 tasksProvider 的派生结果。
    ref.invalidate(tasksProvider);
  }

  Future<void> _openMenu(BuildContext buttonContext) async {
    final l10n = AppLocalizations.of(context)!;
    final box = buttonContext.findRenderObject() as RenderBox?;
    final anchor = box == null || !box.hasSize
        ? null
        : box.localToGlobal(Offset(box.size.width, box.size.height));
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
      globalPosition: anchor,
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
          ),
        ),
      ),
    );
  }
}
