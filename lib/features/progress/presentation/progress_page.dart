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
    // 只订阅「有没有活跃运行」这一位：进度每变一次就整页重建的话，下面的历史
    // 列表、日志展开区都会被无谓地重画。各块自己按需订阅（见 _ActiveRun 的
    // 子组件），刷新范围才收得住。
    final hasActive = ref.watch(runControllerProvider.select(_hasActiveRun));
    final history = ref.watch(runHistoryProvider);
    final tasks = ref.watch(tasksProvider);
    final taskNames = switch (tasks) {
      AsyncData(:final value) => {for (final task in value) task.id: task.name},
      _ => <String, String>{},
    };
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
            const Card(
              margin: EdgeInsets.zero,
              child: Padding(padding: EdgeInsets.all(16), child: _ActiveRun()),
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

/// 远端下载没有 RunRecord（sessionOnly），跑完后靠 label 把结果卡片留住，
/// 直到下次运行覆盖；它不写 runs 表，所以软件退出后下载任务就消失了。
bool _hasActiveRun(RunViewState state) =>
    state.running ||
    state.record != null ||
    state.errorCode != null ||
    state.label != null;

/// 活跃运行卡片：外壳只负责排版，每一块自己订阅需要的状态。
class _ActiveRun extends StatelessWidget {
  const _ActiveRun();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ActiveHeader(),
        SizedBox(height: 12),
        _ActiveProgress(),
        _ActiveError(),
        _ActiveQueue(),
        _ActiveLog(),
      ],
    );
  }
}

/// 标题行：任务名 · 阶段 + 取消/状态。
class _ActiveHeader extends ConsumerWidget {
  const _ActiveHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final info = ref.watch(
      runControllerProvider.select(
        (state) => (
          taskName: state.task?.name,
          label: state.label,
          recordTaskId: state.record?.taskId,
          phase: state.progress?.phase ?? state.record?.phase ?? RunPhase.idle,
          running: state.running,
          cancelling: state.cancelling,
          status: state.record?.status,
        ),
      ),
    );
    final name = info.taskName ?? info.recordTaskId ?? info.label ?? '';
    final status = info.status;

    return Row(
      children: [
        Expanded(
          child: Text(
            l10n.progressRunningTitle(name, phaseLabel(l10n, info.phase)),
            style: theme.textTheme.titleMedium,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        // 点了取消到真正停下之间还有一两秒（要等连接断掉），按钮换成这句
        // 提示，否则看起来像「点了没反应」。
        if (info.running && info.cancelling)
          Text(
            l10n.progressCancelling,
            key: const Key('progress-cancelling'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        else if (info.running)
          TextButton(
            onPressed: () => ref.read(runControllerProvider.notifier).cancel(),
            child: Text(l10n.progressCancel),
          )
        else if (status != null)
          _StatusBadge(status: status),
      ],
    );
  }
}

/// 进度条 + 传输指标。
///
/// 网络传输（上传/下载）额外给「已完成/总大小、百分比、1 秒平均网速、剩余
/// 时间」四项；压缩、校验这些阶段只报文件数，免得把压缩吞吐说成「网速」。
class _ActiveProgress extends ConsumerWidget {
  const _ActiveProgress();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final snapshot = ref.watch(
      runControllerProvider.select(
        (state) => (progress: state.progress, running: state.running),
      ),
    );
    final progress = snapshot.progress;
    if (progress == null) return const SizedBox.shrink();

    final percent = (progress.fraction * 100).round();
    final transfer = progress.phase == RunPhase.transfer;
    final eta = progress.eta;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: LinearProgressIndicator(value: progress.fraction)),
            const SizedBox(width: 10),
            Text(
              l10n.progressPercent(percent),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            if (transfer && progress.totalBytes > 0)
              Text(
                l10n.progressTransferSize(
                  formatBytes(progress.doneBytes),
                  formatBytes(progress.totalBytes),
                ),
                key: const Key('progress-transfer-size'),
                style: theme.textTheme.bodySmall,
              ),
            Text(
              l10n.progressFiles(progress.doneFiles, progress.totalFiles),
              style: theme.textTheme.bodySmall,
            ),
            if (transfer) ...[
              // 跑完就停手：结束后的「网速 0 B/s · 剩余 --:--」只会添乱。
              if (snapshot.running) ...[
                Text(
                  l10n.progressSpeedNow(formatSpeed(progress.speed)),
                  key: const Key('progress-transfer-speed'),
                  style: theme.textTheme.bodySmall,
                ),
                Text(
                  eta == null
                      ? l10n.progressEtaUnknown
                      : l10n.progressEta(formatDuration(eta)),
                  key: const Key('progress-transfer-eta'),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ] else if (snapshot.running && progress.speed > 0) ...[
              Text(
                l10n.progressSpeedNow(formatSpeed(progress.speed)),
                style: theme.textTheme.bodySmall,
              ),
              if (eta != null)
                Text(
                  l10n.progressEta(formatDuration(eta)),
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ],
        ),
      ],
    );
  }
}

/// 错误提示与「补写清单」入口。
class _ActiveError extends ConsumerWidget {
  const _ActiveError();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final state = ref.watch(
      runControllerProvider.select(
        (state) => (errorCode: state.errorCode, running: state.running),
      ),
    );
    final errorCode = state.errorCode;
    if (errorCode == null) return const SizedBox.shrink();

    // 取消是用户自己按的，不该用报错的红色——只在日志里留一条「已取消」。
    if (errorCode == 'run.cancelled') {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          l10n.runStatusCancelled,
          key: const Key('progress-cancelled'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Text(
          errorCode == 'remote.downloadFailed'
              ? l10n.progressDownloadFailed
              : l10n.progressError(errorCode),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.error,
          ),
        ),
        // 弹框里选了「稍后处理」也还有救：文件都在，补写清单就够，别逼用户
        // 重跑整个任务（无变更的运行根本不会走到写清单那一步）。
        if (!state.running && errorCode == manifestErrorCode) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('progress-retry-manifest'),
            onPressed: () async {
              final ok = await ref
                  .read(runControllerProvider.notifier)
                  .retryManifest();
              if (!context.mounted || ok) return;
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(l10n.manifestRetryFailed)));
            },
            icon: const Icon(Icons.refresh, size: 16),
            label: Text(l10n.manifestRetryAction),
          ),
        ],
      ],
    );
  }
}

/// 压缩模式的产物队列。
class _ActiveQueue extends ConsumerWidget {
  const _ActiveQueue();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final queue = ref.watch(
      runControllerProvider.select((state) => state.compressQueue),
    );
    if (queue.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text(l10n.progressCompressQueue, style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        for (final item in queue) _QueueRow(item: item),
      ],
    );
  }
}

/// 日志：只有展开时才占空间，且只在日志真的变化时重建。
class _ActiveLog extends ConsumerWidget {
  const _ActiveLog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final log = ref.watch(runControllerProvider.select((state) => state.log));

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 8),
          title: Text(l10n.progressLog, style: theme.textTheme.titleSmall),
          children: [
            SizedBox(
              height: 180,
              child: ListView.builder(
                itemCount: log.length,
                itemBuilder: (context, index) {
                  final event = log[log.length - 1 - index];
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
