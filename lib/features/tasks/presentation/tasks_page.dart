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
import '../../../domain/security/zip_password.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../compress_settings/presentation/password_prompt_dialog.dart';
import '../../progress/application/run_controller.dart';
import '../../progress/presentation/manifest_retry_dialog.dart';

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

  void _onMenuSelected(String value) {
    switch (value) {
      case 'diff':
        AppLogger.instance.info('ui', 'task.diff', {
          'taskId': task.id,
          'name': task.name,
        });
        context.push('/tasks/diff', extra: task);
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
    final runState = ref.watch(runControllerProvider);
    final latestAsync = ref.watch(latestRunProvider(task.id));
    final latest = switch (latestAsync) {
      AsyncData(:final value) => value,
      _ => null,
    };
    final runningThis = runState.running && runState.task?.id == task.id;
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
      // 不自动跳转进度页：用户点执行往往还要接着点别的任务，被强行带走很烦。
      // 进度页在左侧导航里，需要看时自己切过去。
      //
      // 但「文件都传完了、只有校验清单没写进去」要当场问一句：用户看到的
      // 是「部分成功」，不解释清楚会以为文件没备份上，重跑一次又要重传一遍。
      if (!context.mounted) return;
      await ManifestRetryDialog.showIfNeeded(context, ref);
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
                  onPressed: run,
                  child: Text(interrupted ? l10n.resumeRun : l10n.runNow),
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
