import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/format/byte_format.dart';
import '../../../../core/widgets/app_alert.dart';
import '../../../../core/widgets/settings_section_card.dart';
import '../../../../data/backup/webdav_backup.dart';
import '../../../../domain/backup/auto_backup_config.dart';
import '../../../../domain/models/remote.dart';
import '../../../../domain/models/remote_config.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../common/local_file_picker.dart';
import '../../../common/remote_folder_dialog.dart';
import '../application/backup_controller.dart';
import '../application/backup_local_dir_store.dart';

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
    final configAsync = ref.watch(autoBackupConfigProvider);
    final config = configAsync.value ?? const AutoBackupConfig();
    // 只在配置真的读到之后回填：页面现在不再等任何 IO，首帧拿到的可能还是
    // 加载中的占位默认值，拿它顶上去就等于把用户的真实配置冲掉。
    if (configAsync.hasValue) _seed(config);
    final remotes = ref.watch(remotesProvider).value ?? const [];

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        if (widget.state.busy) const LinearProgressIndicator(minHeight: 2),
        _targetSection(l10n, remotes),
        _actionsSection(context, l10n),
        SettingsSectionCard(
          title: l10n.backupAutoTitle,
          children: [
            SwitchListTile(
              secondary: const Icon(Icons.schedule_outlined),
              title: Text(l10n.backupAutoHint),
              value: config.enabled,
              onChanged: (value) =>
                  ref.read(autoBackupConfigProvider.notifier).setEnabled(value),
            ),
          ],
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- 备份目标

  Widget _targetSection(AppLocalizations l10n, List<RemoteConfig> remotes) {
    final webdavRemotes = [
      for (final remote in remotes)
        if (remote.kind == RemoteKind.webdav) remote,
    ];
    // 配置里存的设备可能已被删除，此时下拉框不能保留一个不存在的值。
    final known = webdavRemotes.any((remote) => remote.id == _remoteId);
    return SettingsSectionCard(
      title: l10n.backupTargetTitle,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: DropdownButtonFormField<String>(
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
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: TextFormField(
            key: const Key('backup-target-path'),
            controller: _path,
            readOnly: true,
            onTap: _pickRemotePath,
            decoration: InputDecoration(
              labelText: l10n.backupTargetPath,
              suffixIcon: const Icon(Icons.folder_open, size: 18),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: TextFormField(
            key: const Key('backup-target-keep'),
            controller: _keep,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: l10n.backupTargetKeep),
            onChanged: (_) => _scheduleKeepSave(),
            onFieldSubmitted: (_) => _saveTarget(),
          ),
        ),
      ],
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
      _alert(l10n.backupTargetMissing, kind: AppAlertKind.warning);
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
    // 配置还没读到时不动手：否则会拿占位的默认值覆盖用户已有的设置。
    final loaded = ref.read(autoBackupConfigProvider);
    if (!loaded.hasValue) return;
    final config = loaded.value!;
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

  /// 手动备份/还原操作放同一组，跟自动备份分开。
  Widget _actionsSection(BuildContext context, AppLocalizations l10n) {
    final busy = widget.state.busy;
    return SettingsSectionCard(
      title: l10n.backupRestore,
      children: [
        _actionTile(
          key: 'backup-now',
          icon: Icons.cloud_upload_outlined,
          label: l10n.backupNow,
          onTap: busy ? null : _backupNow,
        ),
        _actionTile(
          key: 'backup-restore',
          icon: Icons.cloud_download_outlined,
          label: l10n.backupRestoreFromRemote,
          onTap: busy ? null : _restoreFromRemote,
        ),
        _actionTile(
          key: 'backup-export',
          icon: Icons.download_outlined,
          label: l10n.backupExportLocal,
          onTap: busy ? null : _exportLocal,
        ),
        _actionTile(
          key: 'backup-import',
          icon: Icons.file_open_outlined,
          label: l10n.backupImportLocal,
          onTap: busy ? null : _importLocal,
        ),
      ],
    );
  }

  Widget _actionTile({
    required String key,
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
  }) => ListTile(
    key: Key(key),
    leading: Icon(icon, size: 22),
    title: Text(label),
    trailing: const Icon(Icons.chevron_right, size: 18),
    onTap: onTap,
  );

  Future<void> _backupNow() async {
    await _saveTarget();
    if (!mounted) return;
    final controller = ref.read(backupControllerProvider.notifier);
    await controller.backupNow();
    if (!mounted) return;
    _report();
  }

  /// 一键备份到本地：只由系统「另存为」决定落点，应用没有默认导出目录。
  Future<void> _exportLocal() async {
    final suggested = WebDavBackupStore.localNameFor(
      WebDavBackupStore.fileNameFor(
        platform: Platform.operatingSystem,
        at: DateTime.now(),
      ),
    );
    final rememberDir = defaultTargetPlatform == TargetPlatform.windows;
    final dirStore = ref.read(backupLocalDirStoreProvider);
    final initial = rememberDir ? await dirStore.last() : null;
    if (!mounted) return;
    final path = await ref
        .read(localFilePickerProvider)
        .pickSaveFile(initialDirectory: initial, suggestedName: suggested);
    if (path == null || !mounted) return;
    if (rememberDir) await dirStore.rememberFromFile(path);
    if (!mounted) return;
    final controller = ref.read(backupControllerProvider.notifier);
    await controller.exportLocal(path: path);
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
    final currentPlatform = Platform.operatingSystem;
    final entries = [
      for (final entry in state?.remoteEntries ?? const <BackupEntry>[])
        if (entry.platform == currentPlatform) entry,
    ];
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
    _report();
  }

  /// 一键还原：用系统「打开文件」对话框选任意位置的备份包。
  Future<void> _importLocal() async {
    final l10n = AppLocalizations.of(context)!;
    final rememberDir = defaultTargetPlatform == TargetPlatform.windows;
    final dirStore = ref.read(backupLocalDirStoreProvider);
    final initial = rememberDir ? await dirStore.last() : null;
    if (!mounted) return;
    final path = await ref
        .read(localFilePickerProvider)
        .pickOpenFile(initialDirectory: initial);
    if (path == null || !mounted) return;
    if (rememberDir) await dirStore.rememberFromFile(path);
    if (!mounted) return;
    if (!await _confirmRestore(l10n)) return;
    await ref.read(backupControllerProvider.notifier).importLocalPath(path);
    if (!mounted) return;
    _report();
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

  /// 只把失败提示出来：成功由页面内容本身（列表/状态）体现，不弹任何提示。
  void _report() {
    final l10n = AppLocalizations.of(context)!;
    final next = ref.read(backupControllerProvider).value;
    final error = next?.errorCode;
    if (error != null) _alert(_errorText(l10n, error));
  }

  void _alert(String message, {AppAlertKind kind = AppAlertKind.error}) {
    showAppAlert(context, message, kind: kind);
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
