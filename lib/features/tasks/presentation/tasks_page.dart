import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/widgets/action_menu.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../domain/models/run_record.dart';
import '../../../domain/models/task.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../progress/application/run_controller.dart';
import '../../progress/presentation/run_labels.dart';
import 'task_labels.dart';

class TasksPage extends ConsumerWidget {
  const TasksPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final tasksAsync = ref.watch(tasksProvider);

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
                _TaskCard(task: tasks[index], tasks: tasks),
          );
        },
      ),
    );
  }
}

/// 任务卡片：紧凑三行（标题 / 描述 / 标签），操作放在右侧。
///
/// 菜单入口不再是卡片上的「⋮」：桌面端右键、移动端长按。卡片因此能省掉
/// 一整列的按钮宽度，信息密度更高。
class _TaskCard extends ConsumerWidget {
  const _TaskCard({required this.task, required this.tasks});

  final Task task;
  final List<Task> tasks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final runState = ref.watch(runControllerProvider);
    final latestAsync = ref.watch(latestRunProvider(task.id));
    final latest = switch (latestAsync) {
      AsyncData(:final value) => value,
      _ => null,
    };
    final runningThis = runState.running && runState.task?.id == task.id;
    final interrupted = !runningThis && latest?.status == RunStatus.interrupted;

    Future<void> pin() async {
      final others = tasks
          .map((item) => item.id)
          .where((id) => id != task.id)
          .toList();
      await ref.read(taskServiceProvider).reorder([task.id, ...others]);
      ref.invalidate(tasksProvider);
    }

    Future<void> delete() async {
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
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.saveFailed(error.code ?? ''))),
          );
        }
      }
      ref.invalidate(tasksProvider);
    }

    final actions = <MenuAction<String>>[
      MenuAction(
        value: 'edit',
        label: l10n.editTask,
        icon: Icons.edit_outlined,
      ),
      MenuAction(
        value: 'pin',
        label: l10n.pinTask,
        icon: Icons.vertical_align_top,
      ),
      if (runningThis)
        MenuAction(
          value: 'stop',
          label: l10n.taskStop,
          icon: Icons.stop_circle_outlined,
          destructive: true,
        ),
      MenuAction(
        value: 'delete',
        label: l10n.deleteTask,
        icon: Icons.delete_outline,
        destructive: true,
      ),
    ];

    return ContextMenuRegion(
      key: Key('task-card-${task.id}'),
      actions: actions,
      onSelected: (value) => switch (value) {
        'edit' => context.push('/tasks/edit', extra: task),
        'pin' => pin(),
        'stop' => ref.read(runControllerProvider.notifier).cancel(),
        'delete' => delete(),
        _ => null,
      },
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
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
                      const SizedBox(height: 2),
                      Text(
                        task.description,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _Tag(
                          icon: directionIcon(task.direction),
                          label: directionLabel(l10n, task.direction),
                        ),
                        _Tag(label: modeLabel(l10n, task.mode)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (runningThis)
                      Text(
                        l10n.taskRunningBadge(
                          ((runState.progress?.fraction ?? 0) * 100).round(),
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      )
                    else if (latest != null)
                      Text(
                        '${statusLabel(l10n, latest.status)} · '
                        '${DateFormat('MM-dd HH:mm').format(latest.startedAt.toLocal())}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (runningThis)
                    _RunningButton(
                      key: Key('task-stop-${task.id}'),
                      fraction: runState.progress?.fraction ?? 0,
                      label: l10n.taskStop,
                      onPressed: () {
                        AppLogger.instance.info('ui', 'task.stop', {
                          'taskId': task.id,
                          'runId': runState.record?.id ?? '',
                        });
                        ref.read(runControllerProvider.notifier).cancel();
                      },
                    )
                  else
                    FilledButton(
                      key: Key('task-run-${task.id}'),
                      style: FilledButton.styleFrom(
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        minimumSize: const Size(0, 34),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        textStyle: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: () {
                        if (!_ensureIdle(context, l10n, ref, task)) return;
                        if (interrupted) {
                          AppLogger.instance.info('ui', 'task.resume', {
                            'taskId': task.id,
                            'runId': latest?.id ?? '',
                          });
                          ref
                              .read(runControllerProvider.notifier)
                              .resume(task, latest!);
                        } else {
                          AppLogger.instance.info('ui', 'task.run', {
                            'taskId': task.id,
                            'name': task.name,
                            'mode': task.mode.name,
                            'direction': task.direction.name,
                          });
                          ref.read(runControllerProvider.notifier).start(task);
                        }
                        context.go('/progress');
                      },
                      child: Text(interrupted ? l10n.resumeRun : l10n.runNow),
                    ),
                  const SizedBox(height: 2),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 30),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(fontSize: 12),
                      foregroundColor: theme.colorScheme.onSurfaceVariant,
                    ),
                    onPressed: () {
                      AppLogger.instance.info('ui', 'task.diff', {
                        'taskId': task.id,
                        'name': task.name,
                      });
                      context.push('/tasks/diff', extra: task);
                    },
                    icon: const Icon(Icons.compare_arrows, size: 16),
                    label: Text(l10n.detectChanges),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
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

/// 卡片上的小标签：与描述文字同字号（12），带边框的圆角矩形。
class _Tag extends StatelessWidget {
  const _Tag({required this.label, this.icon});

  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12,
              color: color,
            ),
          ),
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
