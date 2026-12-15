import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/widgets/button_spinner.dart';
import '../../../core/format/byte_format.dart';
import '../../../core/logging/app_logger.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_entry.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/remote_properties.dart';

/// 远端条目的「属性」弹框：大小、创建/修改时间，文件夹额外给递归统计。
///
/// 文件夹大小要把子目录全部拉一遍才知道，所以弹框先亮出已知信息，统计在后台
/// 逐层进行；关掉弹框即停止统计，不在后台继续拉目录。
class RemotePropertiesDialog extends ConsumerStatefulWidget {
  const RemotePropertiesDialog({
    super.key,
    required this.remote,
    required this.entry,
  });

  final RemoteConfig remote;
  final RemoteEntry entry;

  static Future<void> show(
    BuildContext context, {
    required RemoteConfig remote,
    required RemoteEntry entry,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => RemotePropertiesDialog(remote: remote, entry: entry),
    );
  }

  @override
  ConsumerState<RemotePropertiesDialog> createState() =>
      _RemotePropertiesDialogState();
}

class _RemotePropertiesDialogState
    extends ConsumerState<RemotePropertiesDialog> {
  RemoteFolderStats? _stats;

  /// 统计中的实时进度（已扫描目录数、已发现文件数）。
  RemoteFolderStats? _progress;
  String? _statsError;

  bool get _isFolder => widget.entry.isDirectory;

  @override
  void initState() {
    super.initState();
    if (_isFolder) _loadStats();
  }

  Future<void> _loadStats() async {
    try {
      final stats = await collectRemoteFolderStats(
        ref.read(remoteServiceProvider),
        widget.remote,
        widget.entry.path,
        isCancelled: () => !mounted,
        onProgress: (progress) {
          if (!mounted) return;
          setState(() => _progress = progress);
        },
      );
      if (!mounted) return;
      setState(() {
        _stats = stats;
        _progress = null;
      });
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'remote',
        'properties.statsFailed',
        error,
        stack,
        {'remoteId': widget.remote.id, 'path': widget.entry.path},
      );
      if (!mounted) return;
      setState(() {
        _statsError = error is AppError ? error.summary : error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final entry = widget.entry;
    final stats = _stats;
    // 文件夹要等递归统计结束：结果没出来也没报错时在两个汇总行前显示转圈。
    final calculating = _isFolder && stats == null && _statsError == null;

    return AlertDialog(
      title: Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _PropertyRow(
              label: l10n.propertiesSize,
              value: _sizeText(l10n, stats),
              loading: calculating,
            ),
            if (_isFolder)
              _PropertyRow(
                label: l10n.propertiesContains,
                value: _containsText(l10n, stats),
                error: _statsError != null,
              ),
            // 统计失败时把原因摆出来：网络/权限问题光看「—」不知道怎么回事。
            if (_statsError != null) ...[
              const SizedBox(height: 8),
              Text(
                '${l10n.propertiesStatsFailed}\n$_statsError',
                key: const Key('properties-stats-error'),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 10),
            const Divider(height: 1),
            const SizedBox(height: 10),
            _PropertyRow(
              label: l10n.propertiesCreated,
              value: _timeText(entry.created),
            ),
            const SizedBox(height: 6),
            _PropertyRow(
              label: l10n.propertiesModified,
              value: _timeText(entry.modified),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('properties-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.close),
        ),
      ],
    );
  }

  /// 大小：文件直接用列表里的大小；文件夹要等递归统计结束。
  String _sizeText(AppLocalizations l10n, RemoteFolderStats? stats) {
    if (!_isFolder) return _formatSize(l10n, widget.entry.size);
    if (stats == null) {
      return _statsError == null ? l10n.propertiesCalculating : '—';
    }
    return _formatSize(l10n, stats.bytes);
  }

  String _containsText(AppLocalizations l10n, RemoteFolderStats? stats) {
    if (stats == null) {
      if (_statsError != null) return '—';
      final progress = _progress;
      if (progress == null) return l10n.propertiesCalculating;
      return l10n.propertiesCalculatingProgress(
        progress.scannedFolders,
        progress.files,
      );
    }
    return l10n.propertiesContainsValue(stats.files, stats.folders);
  }

  /// `735 KB (753,127 字节)`：和资源管理器一样同时给可读值与精确字节数。
  String _formatSize(AppLocalizations l10n, int bytes) {
    return l10n.propertiesSizeValue(
      formatBytes(bytes),
      NumberFormat.decimalPattern().format(bytes),
    );
  }

  String _timeText(DateTime? time) {
    if (time == null) return '—';
    return DateFormat('yyyy-MM-dd HH:mm:ss').format(time.toLocal());
  }
}

/// 属性表格的一行：左标签、右值（可选中复制）。
class _PropertyRow extends StatelessWidget {
  const _PropertyRow({
    required this.label,
    required this.value,
    this.error = false,
    this.loading = false,
  });

  final String label;
  final String value;
  final bool error;

  /// 该行数值仍在计算中：在文字前显示小转圈。
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (loading) ...[
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: ButtonSpinner(size: 12),
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Text(
                    value,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: error ? theme.colorScheme.error : null,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
