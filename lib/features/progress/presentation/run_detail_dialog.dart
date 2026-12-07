import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/format/byte_format.dart';
import '../../../domain/models/run_item.dart';
import '../../../domain/models/run_record.dart';
import '../../../l10n/generated/app_localizations.dart';
import 'run_labels.dart';

/// 最近任务详情：这次运行动了哪些文件、成功失败、失败原因。
///
/// 明细来自 `run_items` 表（运行过程中逐条写入），不是从日志里反推——
/// 日志会被轮转清掉，而「上次到底改了哪几个文件」必须长期可查。
///
/// 压缩任务的明细是「压缩包」而不是文件：[isCompress] 只影响单位与标题，
/// 增 / 改 / 删三态的图标与文案两处通用。
class RunDetailDialog extends ConsumerWidget {
  const RunDetailDialog({
    super.key,
    required this.record,
    this.taskName,
    this.isCompress = false,
  });

  final RunRecord record;
  final String? taskName;
  final bool isCompress;

  static Future<void> show(
    BuildContext context, {
    required RunRecord record,
    String? taskName,
    bool isCompress = false,
  }) => showDialog<void>(
    context: context,
    builder: (_) => RunDetailDialog(
      record: record,
      taskName: taskName,
      isCompress: isCompress,
    ),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final itemsAsync = ref.watch(runItemsProvider(record.id));
    final screen = MediaQuery.sizeOf(context);
    final wide = screen.width >= 640;

    return AlertDialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: wide ? 40 : 12,
        vertical: wide ? 40 : 12,
      ),
      contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 12, 0),
      title: Row(
        children: [
          Expanded(
            child: Text(
              taskName ?? record.taskId,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          _StatusPill(status: record.status),
          IconButton(
            tooltip: l10n.close,
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      content: SizedBox(
        width: 640,
        height: wide ? 460 : screen.height * 0.72,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _meta(theme, l10n),
            if (record.error != null) ...[
              const SizedBox(height: 12),
              _errorBox(theme, l10n, record.error!),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Text(
                  isCompress ? l10n.runDetailArchives : l10n.runDetailFiles,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(width: 8),
                if (itemsAsync.asData?.value.isNotEmpty ?? false)
                  Text(
                    isCompress
                        ? l10n.runDetailArchivesCount(
                            itemsAsync.asData!.value.length,
                          )
                        : l10n.runDetailFilesCount(
                            itemsAsync.asData!.value.length,
                          ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: itemsAsync.when(
                loading: () => const Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
                error: (error, _) => Center(
                  child: Text(
                    error.toString(),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
                data: (items) => items.isEmpty
                    ? Center(
                        child: Text(
                          isCompress
                              ? l10n.runDetailArchivesEmpty
                              : l10n.runDetailEmpty,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 1,
                          color: theme.colorScheme.outlineVariant.withAlpha(80),
                        ),
                        itemBuilder: (context, index) =>
                            _ItemRow(item: items[index]),
                      ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.close),
        ),
      ],
    );
  }

  Widget _meta(ThemeData theme, AppLocalizations l10n) {
    final duration = record.finishedAt?.difference(record.startedAt);
    // 总大小优先取计划值：部分完成时「计划 5 GB、传了 2 GB」比只报 2 GB 有用。
    final totalBytes = record.plannedBytes > 0
        ? record.plannedBytes
        : record.doneBytes;
    // 平均网速 = 已完成字节 / 总耗时，回答「这次整体跑得多快」。
    final averageSpeed = duration == null || duration.inMilliseconds <= 0
        ? 0.0
        : record.doneBytes * 1000 / duration.inMilliseconds;
    final parts = <String>[
      '${l10n.runDetailStartedAt} '
          '${DateFormat('yyyy-MM-dd HH:mm:ss').format(record.startedAt.toLocal())}',
      if (duration != null)
        '${l10n.runDetailDuration} ${formatDuration(duration)}',
      isCompress
          ? l10n.progressArchives(record.doneFiles, record.plannedFiles)
          : l10n.progressFiles(record.doneFiles, record.plannedFiles),
      if (totalBytes > 0)
        '${l10n.runDetailTotalSize} ${formatBytes(totalBytes)}',
      if (record.doneBytes > 0 && record.doneBytes != totalBytes)
        '${l10n.runDetailDoneSize} ${formatBytes(record.doneBytes)}',
      // 不足 1 B/s 的「平均网速」只会显示成 0 B/s，没有信息量，干脆不写。
      if (averageSpeed >= 1)
        '${l10n.runDetailAverageSpeed} ${formatSpeed(averageSpeed)}',
      if (record.deletedFiles > 0)
        '${l10n.runActionDelete} ${record.deletedFiles}',
    ];
    return Text(
      parts.join(' · '),
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }

  Widget _errorBox(
    ThemeData theme,
    AppLocalizations l10n,
    AppErrorSummary error,
  ) {
    final message = error.message ?? '';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer.withAlpha(60),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: theme.colorScheme.error.withAlpha(90)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.error_outline,
                size: 16,
                color: theme.colorScheme.error,
              ),
              const SizedBox(width: 6),
              Text(
                l10n.runDetailFailedReason,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(
            message.isEmpty ? error.code : '${error.code} · $message',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item});

  final RunItem item;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final (icon, color, label) = switch (item.action) {
      RunItemAction.add => (
        Icons.add_circle_outline,
        Colors.green.shade600,
        l10n.runActionAdd,
      ),
      RunItemAction.modify => (
        Icons.edit_outlined,
        Colors.orange.shade700,
        l10n.runActionModify,
      ),
      RunItemAction.delete => (
        Icons.delete_outline,
        theme.colorScheme.error,
        l10n.runActionDelete,
      ),
    };
    final meta = <String>[
      if (item.size > 0) formatBytes(item.size),
      if (item.modified != null)
        DateFormat('yyyy-MM-dd HH:mm').format(item.modified!.toLocal()),
      if (item.errorCode != null) item.errorCode!,
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.relPath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  meta.isEmpty ? label : '$label · ${meta.join(' · ')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _statusIcon(theme, l10n),
        ],
      ),
    );
  }

  Widget _statusIcon(ThemeData theme, AppLocalizations l10n) {
    final (icon, color, tooltip) = switch (item.status) {
      RunItemStatus.ok => (
        Icons.check_circle_outline,
        Colors.green.shade600,
        l10n.runItemOk,
      ),
      RunItemStatus.failed => (
        Icons.error_outline,
        theme.colorScheme.error,
        l10n.runItemFailed,
      ),
      RunItemStatus.skipped => (
        Icons.remove_circle_outline,
        theme.colorScheme.outline,
        l10n.runItemSkipped,
      ),
      RunItemStatus.pending => (
        Icons.schedule,
        theme.colorScheme.onSurfaceVariant,
        l10n.runItemPending,
      ),
    };
    return Tooltip(
      message: tooltip,
      child: Icon(icon, size: 16, color: color),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});

  final RunStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final color = switch (status) {
      RunStatus.success => Colors.green.shade600,
      RunStatus.partial || RunStatus.interrupted => Colors.orange.shade700,
      RunStatus.failed => theme.colorScheme.error,
      RunStatus.cancelled || RunStatus.pending => theme.colorScheme.outline,
      RunStatus.running => theme.colorScheme.primary,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: color.withAlpha(31),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        statusLabel(l10n, status),
        style: theme.textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}
