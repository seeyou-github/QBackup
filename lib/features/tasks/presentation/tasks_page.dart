import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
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
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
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

    Future<void> abandon() async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.abandonRunTitle),
          content: Text(l10n.abandonRunBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l10n.abandonRun),
            ),
          ],
        ),
      );
      if (confirmed != true || latest == null) {
        return;
      }
      await ref.read(runControllerProvider.notifier).abandon(latest);
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    task.name,
                    style: theme.textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: '',
                  onSelected: (value) => switch (value) {
                    'edit' => context.push('/tasks/edit', extra: task),
                    'pin' => pin(),
                    'abandon' => abandon(),
                    'delete' => delete(),
                    _ => null,
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(value: 'edit', child: Text(l10n.editTask)),
                    PopupMenuItem(value: 'pin', child: Text(l10n.pinTask)),
                    if (interrupted)
                      PopupMenuItem(
                        value: 'abandon',
                        child: Text(l10n.abandonRun),
                      ),
                    PopupMenuItem(
                      value: 'delete',
                      child: Text(l10n.deleteTask),
                    ),
                  ],
                ),
              ],
            ),
            if (task.description.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                task.description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                Chip(
                  avatar: Icon(directionIcon(task.direction), size: 16),
                  label: Text(directionLabel(l10n, task.direction)),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  label: Text(modeLabel(l10n, task.mode)),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 4),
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
            Row(
              children: [
                TextButton.icon(
                  onPressed: () {
                    AppLogger.instance.info('ui', 'task.diff', {
                      'taskId': task.id,
                      'name': task.name,
                    });
                    context.push('/tasks/diff', extra: task);
                  },
                  icon: const Icon(Icons.compare_arrows),
                  label: Text(l10n.detectChanges),
                ),
                const Spacer(),
                FilledButton.tonalIcon(
                  onPressed: interrupted
                      ? () {
                          if (!_ensureIdle(context, l10n, ref, task)) return;
                          AppLogger.instance.info('ui', 'task.resume', {
                            'taskId': task.id,
                            'runId': latest?.id ?? '',
                          });
                          ref
                              .read(runControllerProvider.notifier)
                              .resume(task, latest!);
                          context.go('/progress');
                        }
                      : () {
                          if (!_ensureIdle(context, l10n, ref, task)) return;
                          AppLogger.instance.info('ui', 'task.run', {
                            'taskId': task.id,
                            'name': task.name,
                            'mode': task.mode.name,
                            'direction': task.direction.name,
                          });
                          ref.read(runControllerProvider.notifier).start(task);
                          context.go('/progress');
                        },
                  icon: const Icon(Icons.play_arrow),
                  label: Text(interrupted ? l10n.resumeRun : l10n.runNow),
                ),
              ],
            ),
          ],
        ),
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
