import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/format/byte_format.dart';
import '../../../../data/backup/webdav_backup.dart';
import '../../../../domain/backup/auto_backup_config.dart';
import '../../../../domain/models/remote.dart';
import '../../../../domain/models/remote_config.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../common/remote_folder_dialog.dart';
import '../application/backup_controller.dart';

/// 备份还原页（设计文档 §9.9）。
///
/// 版面按设计稿：备份目标（设备 / 目录 / 保留份数）→ 立即备份 + 从 WebDAV 还原
/// → 自动备份开关 → 一键导出 + 一键导入。历史版本与本地导出不再常驻成列表，
/// 只在「从 WebDAV 还原 / 一键导入」时从底部弹出。
class BackupRestorePage extends ConsumerWidget {
  const BackupRestorePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final state = ref.watch(backupControllerProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.backupRestore)),
      body: state.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text(error.toString())),
        data: (value) => _Body(state: value),
      ),
    );
  }
}

class _Body extends ConsumerStatefulWidget {
  const _Body({required this.state});

  final BackupPageState state;

  @override
  ConsumerState<_Body> createState() => _BodyState();
}

class _BodyState extends ConsumerState<_Body> {
  final TextEditingController _path = TextEditingController();
  final TextEditingController _keep = TextEditingController();
  String? _remoteId;

  /// 配置只在首次拿到时回填一次：之后的输入/保存都不该被 Provider 的刷新覆盖，
  /// 否则用户刚改的字会被打回去。
  bool _seeded = false;
  Timer? _keepDebounce;
  bool _saving = false;

  AutoBackupConfig get _config =>
      ref.watch(autoBackupConfigProvider).value ?? const AutoBackupConfig();

  @override
  void dispose() {
    _keepDebounce?.cancel();
    _path.dispose();
    _keep.dispose();
    super.dispose();
  }

  void _seed(AutoBackupConfig config) {
    if (_seeded) return;
    _seeded = true;
    _path.text = config.path;
    _keep.text = '${config.keep}';
    _remoteId = config.remoteId.isEmpty ? null : config.remoteId;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final config = _config;
    _seed(config);
    final remotes = ref.watch(remotesProvider).value ?? const [];

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        if (widget.state.busy) const LinearProgressIndicator(minHeight: 2),
        _targetSection(context, l10n, config, remotes),
        const Divider(height: 24),
        _restoreRow(context, l10n),
        const Divider(height: 24),
        SwitchListTile(
          secondary: const Icon(Icons.schedule_outlined),
          title: Text(l10n.backupAutoTitle),
          subtitle: Text(l10n.backupAutoHint),
          value: config.enabled,
          onChanged: (value) =>
              ref.read(autoBackupConfigProvider.notifier).setEnabled(value),
        ),
        const Divider(height: 24),
        _localRow(context, l10n),
      ],
    );
  }

  // ---------------------------------------------------------------- 备份目标

  Widget _targetSection(
    BuildContext context,
    AppLocalizations l10n,
    AutoBackupConfig config,
    List<RemoteConfig> remotes,
  ) {
    final webdavRemotes = [
      for (final remote in remotes)
        if (remote.kind == RemoteKind.webdav) remote,
    ];
    // 配置里存的设备可能已被删除，此时下拉框不能保留一个不存在的值。
    final known = webdavRemotes.any((remote) => remote.id == _remoteId);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.backupTargetTitle,
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: const Key('backup-target-remote'),
            initialValue: known ? _remoteId : null,
            decoration: InputDecoration(labelText: l10n.backupTargetRemote),
            items: [
              for (final remote in webdavRemotes)
                DropdownMenuItem(value: remote.id, child: Text(remote.name)),
            ],
            onChanged: (value) {
              setState(() => _remoteId = value);
              _saveTarget();
            },
          ),
          const SizedBox(height: 12),
          TextFormField(
            key: const Key('backup-target-path'),
            controller: _path,
            readOnly: true,
            onTap: _pickRemotePath,
            decoration: InputDecoration(
              labelText: l10n.backupTargetPath,
              suffixIcon: const Icon(Icons.folder_open, size: 18),
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            key: const Key('backup-target-keep'),
            controller: _keep,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: l10n.backupTargetKeep),
            onChanged: (_) => _scheduleKeepSave(),
            onFieldSubmitted: (_) => _saveTarget(),
          ),
        ],
      ),
    );
  }

  Future<void> _pickRemotePath() async {
    final l10n = AppLocalizations.of(context)!;
    final remoteId = _remoteId;
    final remotes = ref.read(remotesProvider).value ?? const <RemoteConfig>[];
    RemoteConfig? remote;
    for (final candidate in remotes) {
      if (candidate.id == remoteId) remote = candidate;
    }
    if (remote == null) {
      _toast(l10n.backupTargetMissing);
      return;
    }
    // 复用任务编辑页的远端目录选择器，两处选目录长得一样。
    final picked = await RemoteFolderDialog.show(
      context,
      remote: remote,
      initialPath: _path.text,
    );
    if (picked == null || !mounted) return;
    setState(() => _path.text = picked);
    await _saveTarget();
  }

  /// 保留份数是边输边存的，加一点防抖，避免每敲一个数字写一次设置表。
  void _scheduleKeepSave() {
    _keepDebounce?.cancel();
    _keepDebounce = Timer(const Duration(milliseconds: 500), _saveTarget);
  }

  /// 把当前输入写回配置；没有变化时不写（避免无谓的 Provider 刷新）。
  ///
  /// 点「立即备份 / 从 WebDAV 还原」前会先调一次，所以即便用户刚改完份数就
  /// 立刻点按钮，用的也是新值。
  Future<void> _saveTarget() async {
    if (!mounted || _saving) return;
    _keepDebounce?.cancel();
    final config = _config;
    final keep =
        int.tryParse(_keep.text.trim()) ?? AutoBackupConfig.defaultKeep;
    final path = _path.text.trim();
    final next = config.copyWith(
      remoteId: _remoteId ?? '',
      path: path.isEmpty ? AutoBackupConfig.defaultPath : path,
      keep: keep < 1 ? 1 : keep,
    );
    if (next.remoteId == config.remoteId &&
        next.path == config.path &&
        next.keep == config.keep) {
      return;
    }
    _saving = true;
    try {
      await ref.read(autoBackupConfigProvider.notifier).save(next);
    } finally {
      _saving = false;
    }
  }

  // ------------------------------------------------------------ 备份 / 还原

  Widget _restoreRow(BuildContext context, AppLocalizations l10n) {
    final busy = widget.state.busy;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: _actionButton(
              key: 'backup-now',
              icon: Icons.cloud_upload_outlined,
              label: l10n.backupNow,
              onPressed: busy ? null : _backupNow,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _actionButton(
              key: 'backup-restore',
              icon: Icons.cloud_download_outlined,
              label: l10n.backupRestoreFromRemote,
              onPressed: busy ? null : _restoreFromRemote,
            ),
          ),
        ],
      ),
    );
  }

  Widget _localRow(BuildContext context, AppLocalizations l10n) {
    final busy = widget.state.busy;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: _actionButton(
              key: 'backup-export',
              icon: Icons.download_outlined,
              label: l10n.backupExportLocal,
              onPressed: busy ? null : _exportLocal,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _actionButton(
              key: 'backup-import',
              icon: Icons.file_open_outlined,
              label: l10n.backupImportLocal,
              onPressed: busy ? null : _importLocal,
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionButton({
    required String key,
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
  }) => OutlinedButton.icon(
    key: Key(key),
    onPressed: onPressed,
    icon: Icon(icon, size: 18),
    label: Text(label),
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(0, 42),
      padding: const EdgeInsets.symmetric(horizontal: 12),
    ),
  );

  Future<void> _backupNow() async {
    await _saveTarget();
    if (!mounted) return;
    final controller = ref.read(backupControllerProvider.notifier);
    await controller.backupNow();
    if (!mounted) return;
    _report();
  }

  Future<void> _exportLocal() async {
    final controller = ref.read(backupControllerProvider.notifier);
    await controller.exportLocal();
    if (!mounted) return;
    _report();
  }

  /// 从 WebDAV 还原：先刷新远端列表，再从底部弹出文件清单（每项可删除）。
  Future<void> _restoreFromRemote() async {
    final l10n = AppLocalizations.of(context)!;
    await _saveTarget();
    if (!mounted) return;
    final controller = ref.read(backupControllerProvider.notifier);
    await controller.refresh();
    if (!mounted) return;
    final state = ref.read(backupControllerProvider).value;
    if (state != null && state.errorCode != null) {
      _report();
      return;
    }
    final entries = state?.remoteEntries ?? const <BackupEntry>[];
    final chosen = await _showEntrySheet(
      l10n,
      entries,
      title: l10n.backupRemoteListTitle,
      onDelete: (entry) =>
          ref.read(backupControllerProvider.notifier).deleteRemote(entry),
    );
    if (chosen == null || !mounted) return;
    if (!await _confirmRestore(l10n)) return;
    await controller.restore(chosen);
    if (!mounted) return;
    _report(restore: true);
  }

  Future<void> _importLocal() async {
    final l10n = AppLocalizations.of(context)!;
    final entries =
        ref.read(backupControllerProvider).value?.localEntries ??
        const <BackupEntry>[];
    final chosen = await _showEntrySheet(
      l10n,
      entries,
      title: l10n.backupLocalTitle,
    );
    if (chosen == null || !mounted) return;
    if (!await _confirmRestore(l10n)) return;
    await ref.read(backupControllerProvider.notifier).importLocal(chosen);
    if (!mounted) return;
    _report(restore: true);
  }

  /// 备份文件清单：从底部向上弹出。带 [onDelete] 时每行右侧显示删除按钮。
  Future<BackupEntry?> _showEntrySheet(
    AppLocalizations l10n,
    List<BackupEntry> entries, {
    required String title,
    Future<void> Function(BackupEntry entry)? onDelete,
  }) {
    final rows = List<BackupEntry>.of(entries);
    return showModalBottomSheet<BackupEntry>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    title,
                    style: Theme.of(sheetContext).textTheme.titleSmall,
                  ),
                ),
                if (rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    child: Text(
                      l10n.backupEmpty,
                      style: Theme.of(sheetContext).textTheme.bodySmall,
                    ),
                  )
                else
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final entry = rows[index];
                        return ListTile(
                          key: Key('backup-entry-${entry.name}'),
                          leading: Icon(
                            entry.isAuto
                                ? Icons.autorenew
                                : Icons.inventory_2_outlined,
                          ),
                          title: Text(entry.name),
                          subtitle: Text(_entrySubtitle(l10n, entry)),
                          trailing: onDelete == null
                              ? null
                              : IconButton(
                                  key: Key('backup-delete-${entry.name}'),
                                  tooltip: l10n.delete,
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () async {
                                    await onDelete(entry);
                                    if (!sheetContext.mounted) return;
                                    setSheetState(() => rows.removeAt(index));
                                  },
                                ),
                          onTap: () => Navigator.of(sheetContext).pop(entry),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<bool> _confirmRestore(AppLocalizations l10n) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.restoreConfirmTitle),
        content: Text(l10n.restoreConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.backupRestore),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  /// 把控制器里的结果翻成一条提示：失败优先，其次成功语义键。
  void _report({bool restore = false}) {
    final l10n = AppLocalizations.of(context)!;
    final next = ref.read(backupControllerProvider).value;
    if (next == null) return;
    final error = next.errorCode;
    if (error != null) {
      _toast(_errorText(l10n, error));
      return;
    }
    if (restore) {
      final result = next.lastRestore;
      if (result != null) {
        final summary = l10n.backupRestoredSummary(
          result.tasks,
          result.remotes,
          result.excludeRules,
        );
        final missing = result.remotesMissingCredentials.length;
        _toast(
          missing == 0
              ? '$summary · ${l10n.backupRestoreDone}'
              : '$summary · ${l10n.backupMissingCredentials(missing)}',
        );
        return;
      }
    }
    final notice = next.notice;
    if (notice != null) _toast(_noticeText(l10n, notice));
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }
}

String _entrySubtitle(AppLocalizations l10n, BackupEntry entry) {
  final parts = <String>[
    formatBytes(entry.size),
    if (entry.isAuto)
      l10n.backupEntryAuto
    else if (entry.exportedAt != null)
      _formatTime(entry.exportedAt!.toLocal()),
    if (entry.platform != null) l10n.backupSourcePlatform(entry.platform!),
  ];
  return parts.join(' · ');
}

String _formatTime(DateTime at) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${at.year}.${two(at.month)}.${two(at.day)} '
      '${two(at.hour)}:${two(at.minute)}';
}

String _errorText(AppLocalizations l10n, String code) => switch (code) {
  'backup.target.missing' => l10n.backupTargetMissing,
  'bundle.password' => l10n.compressPasswordWrong,
  _ => '${l10n.backupFailed} ($code)',
};

String _noticeText(AppLocalizations l10n, String notice) => switch (notice) {
  'backup.done' => l10n.backupDone,
  'restore.done' => l10n.backupRestoreDone,
  'export.done' => l10n.backupExportDone,
  _ => notice,
};
