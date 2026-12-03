import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/format/byte_format.dart';
import '../../../domain/models/run_record.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/run_controller.dart';
import 'run_detail_dialog.dart';
import 'run_labels.dart';

class ProgressPage extends ConsumerWidget {
  const ProgressPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(runControllerProvider);
    final history = ref.watch(runHistoryProvider);
    final tasks = ref.watch(tasksProvider);
    final taskNames = switch (tasks) {
      AsyncData(:final value) => {for (final task in value) task.id: task.name},
      _ => <String, String>{},
    };
    // 远端下载没有 RunRecord，跑完后靠 label 把结果卡片留住，直到下次运行覆盖。
    final hasActive =
        state.running ||
        state.record != null ||
        state.errorCode != null ||
        state.label != null;
    final records = history.asData?.value ?? const <RunRecord>[];

    // 没有正在进行的任务、也没有历史记录时整页留白：空状态不摆文字提示。
    if (!hasActive && records.isEmpty) {
      return const Scaffold(backgroundColor: Colors.transparent);
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          if (hasActive)
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: _ActiveRun(state: state, ref: ref),
              ),
            ),
          if (hasActive) const SizedBox(height: 24),
          if (records.isNotEmpty) ...[
            for (final record in records)
              _HistoryTile(record: record, taskName: taskNames[record.taskId]),
          ],
        ],
      ),
    );
  }
}

class _ActiveRun extends StatelessWidget {
  const _ActiveRun({required this.state, required this.ref});

  final RunViewState state;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final task = state.task;
    final record = state.record;
    final progress = state.progress;
    final phase = progress?.phase ?? record?.phase ?? RunPhase.idle;
    final status = record?.status;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.progressRunningTitle(
                  task?.name ?? record?.taskId ?? state.label ?? '',
                  phaseLabel(l10n, phase),
                ),
                style: theme.textTheme.titleMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (state.running)
              TextButton(
                onPressed: () =>
                    ref.read(runControllerProvider.notifier).cancel(),
                child: Text(l10n.progressCancel),
              )
            else if (status != null)
              _StatusBadge(status: status),
          ],
        ),
        const SizedBox(height: 12),
        LinearProgressIndicator(value: progress?.fraction ?? 0),
        const SizedBox(height: 12),
        if (progress != null)
          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              Text(
                l10n.progressFiles(progress.doneFiles, progress.totalFiles),
                style: theme.textTheme.bodySmall,
              ),
              if (state.running && progress.speed > 0)
                Text(
                  l10n.progressSpeed(formatBytes(progress.speed.round())),
                  style: theme.textTheme.bodySmall,
                ),
              if (state.running && progress.eta != null)
                Text(
                  l10n.progressEta(formatDuration(progress.eta!)),
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
        if (state.errorCode != null) ...[
          const SizedBox(height: 8),
          Text(
            state.errorCode == 'remote.downloadFailed'
                ? l10n.progressDownloadFailed
                : l10n.progressError(state.errorCode!),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
        // 弹框里选了「稍后处理」也还有救：文件都在，补写清单就够，别逼用户
        // 重跑整个任务（无变更的运行根本不会走到写清单那一步）。
        if (!state.running && state.errorCode == manifestErrorCode) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('progress-retry-manifest'),
            onPressed: () async {
              final ok = await ref
                  .read(runControllerProvider.notifier)
                  .retryManifest();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    ok ? l10n.manifestRetryOk : l10n.manifestRetryFailed,
                  ),
                ),
              );
            },
            icon: const Icon(Icons.refresh, size: 16),
            label: Text(l10n.manifestRetryAction),
          ),
        ],
        if (state.compressQueue.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(l10n.progressCompressQueue, style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          for (final item in state.compressQueue) _QueueRow(item: item),
        ],
        const SizedBox(height: 8),
        Theme(
          data: theme.copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            title: Text(l10n.progressLog, style: theme.textTheme.titleSmall),
            children: [
              SizedBox(
                height: 180,
                child: ListView.builder(
                  itemCount: state.log.length,
                  itemBuilder: (context, index) {
                    final event = state.log[state.log.length - 1 - index];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        _logText(l10n, event),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: event.phase == null && !event.ok
                              ? theme.colorScheme.error
                              : null,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _logText(AppLocalizations l10n, RunLogEvent event) {
    final phase = event.phase;
    if (phase != null) {
      return l10n.progressLogPhase(phaseLabel(l10n, phase));
    }
    final path = event.path ?? '';
    return event.ok
        ? l10n.progressLogFileDone(path)
        : l10n.progressLogFileFailed(path);
  }
}

/// 压缩队列行：产物名、百分比与文件数，一行一个 zip。
class _QueueRow extends StatelessWidget {
  const _QueueRow({required this.item});

  final CompressQueueItem item;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final (icon, color, label) = switch (item.status) {
      CompressQueueStatus.running => (
        Icons.archive_outlined,
        theme.colorScheme.primary,
        null,
      ),
      CompressQueueStatus.done => (
        Icons.check_circle_outline,
        Colors.green.shade700,
        l10n.progressQueueDone,
      ),
      CompressQueueStatus.failed => (
        Icons.error_outline,
        theme.colorScheme.error,
        l10n.progressQueueFailed,
      ),
      CompressQueueStatus.deleted => (
        Icons.delete_outline,
        theme.colorScheme.outline,
        l10n.progressQueueDeleted,
      ),
    };
    final percent = (item.fraction * 100).round();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ),
              Text(
                label ?? '$percent%',
                style: theme.textTheme.labelSmall?.copyWith(color: color),
              ),
            ],
          ),
          if (item.status == CompressQueueStatus.running) ...[
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: item.fraction,
                minHeight: 3,
              ),
            ),
          ],
          if (item.files > 0)
            Text(
              l10n.progressQueueFiles(item.files),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final RunStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final color = _statusColor(theme, status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withAlpha(31),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        statusLabel(l10n, status),
        style: theme.textTheme.labelMedium?.copyWith(color: color),
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.record, this.taskName});

  final RunRecord record;
  final String? taskName;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final parts = <String>[statusLabel(l10n, record.status)];
    if (record.plannedFiles > 0) {
      parts.add(l10n.progressFiles(record.doneFiles, record.plannedFiles));
    }
    if (record.doneBytes > 0) parts.add(formatBytes(record.doneBytes));
    final finishedAt = record.finishedAt;
    if (finishedAt != null) {
      parts.add(formatDuration(finishedAt.difference(record.startedAt)));
    }
    return InkWell(
      onTap: () =>
          RunDetailDialog.show(context, record: record, taskName: taskName),
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          record.status == RunStatus.success
              ? Icons.check_circle_outline
              : Icons.history,
          color: _statusColor(theme, record.status),
        ),
        title: Text(
          taskName ?? record.taskId,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(parts.join(' · ')),
        trailing: Text(
          DateFormat('MM-dd HH:mm').format(record.startedAt.toLocal()),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

Color _statusColor(ThemeData theme, RunStatus status) => switch (status) {
  RunStatus.success => Colors.green.shade700,
  RunStatus.partial => Colors.orange.shade700,
  RunStatus.failed => theme.colorScheme.error,
  RunStatus.cancelled => theme.colorScheme.outline,
  RunStatus.interrupted => Colors.orange.shade700,
  RunStatus.running => theme.colorScheme.primary,
  RunStatus.pending => theme.colorScheme.outline,
};
