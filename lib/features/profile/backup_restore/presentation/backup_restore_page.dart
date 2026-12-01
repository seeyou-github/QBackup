import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/format/byte_format.dart';
import '../../../../data/backup/webdav_backup.dart';
import '../../../../domain/backup/auto_backup_config.dart';
import '../../../../domain/models/remote.dart';
import '../../../../domain/models/remote_config.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../application/backup_controller.dart';

/// 备份还原页（设计文档 §9.9）：目标选择、手动备份、远端历史、本地导出、
/// 自动备份开关。
class BackupRestorePage extends ConsumerWidget {
  const BackupRestorePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final state = ref.watch(backupControllerProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.backupRestore),
        actions: [
          IconButton(
            tooltip: l10n.retry,
            icon: const Icon(Icons.refresh),
            onPressed: () =>
                ref.read(backupControllerProvider.notifier).refresh(),
          ),
        ],
      ),
      body: state.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text(error.toString())),
        data: (value) => _Body(state: value),
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.state});

  final BackupPageState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config =
        ref.watch(autoBackupConfigProvider).value ?? const AutoBackupConfig();
    final remotes = ref.watch(remotesProvider).value ?? const [];

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        if (state.busy) const LinearProgressIndicator(minHeight: 2),
        _TargetSection(config: config, remotes: remotes),
        const Divider(),
        _AutoSection(config: config),
        const Divider(),
        _ActionsSection(state: state, config: config),
        const Divider(),
        _HistorySection(state: state),
        const Divider(),
        _LocalSection(state: state),
      ],
    );
  }
}

class _TargetSection extends ConsumerStatefulWidget {
  const _TargetSection({required this.config, required this.remotes});

  final AutoBackupConfig config;
  final List<RemoteConfig> remotes;

  @override
  ConsumerState<_TargetSection> createState() => _TargetSectionState();
}

class _TargetSectionState extends ConsumerState<_TargetSection> {
  late String? _remoteId = widget.config.remoteId.isEmpty
      ? null
      : widget.config.remoteId;
  late final TextEditingController _path = TextEditingController(
    text: widget.config.path,
  );
  late final TextEditingController _keep = TextEditingController(
    text: '${widget.config.keep}',
  );

  @override
  void dispose() {
    _path.dispose();
    _keep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final webdavRemotes = [
      for (final remote in widget.remotes)
        if (remote.kind == RemoteKind.webdav) remote,
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.backupTargetTitle,
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: _remoteId,
            decoration: InputDecoration(labelText: l10n.backupTargetRemote),
            items: [
              for (final remote in webdavRemotes)
                DropdownMenuItem(value: remote.id, child: Text(remote.name)),
            ],
            onChanged: (value) => setState(() => _remoteId = value),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _path,
            decoration: InputDecoration(labelText: l10n.backupTargetPath),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _keep,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: l10n.backupTargetKeep),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonal(
              onPressed: _save,
              child: Text(l10n.backupTargetSave),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final keep =
        int.tryParse(_keep.text.trim()) ?? AutoBackupConfig.defaultKeep;
    final path = _path.text.trim();
    await ref
        .read(autoBackupConfigProvider.notifier)
        .save(
          widget.config.copyWith(
            remoteId: _remoteId ?? '',
            path: path.isEmpty ? AutoBackupConfig.defaultPath : path,
            keep: keep < 1 ? 1 : keep,
          ),
        );
    ref.invalidate(backupControllerProvider);
    messenger?.showSnackBar(SnackBar(content: Text(l10n.backupTargetSave)));
  }
}

class _AutoSection extends ConsumerWidget {
  const _AutoSection({required this.config});

  final AutoBackupConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;

    return SwitchListTile(
      secondary: const Icon(Icons.schedule_outlined),
      title: Text(l10n.backupAutoTitle),
      subtitle: Text(l10n.backupAutoHint),
      value: config.enabled,
      onChanged: (value) =>
          ref.read(autoBackupConfigProvider.notifier).setEnabled(value),
    );
  }
}

class _ActionsSection extends ConsumerWidget {
  const _ActionsSection({required this.state, required this.config});

  final BackupPageState state;
  final AutoBackupConfig config;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final controller = ref.read(backupControllerProvider.notifier);
    final busy = state.busy;

    void report(BackupPageState next) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      final error = next.errorCode;
      final notice = next.notice;
      if (error != null) {
        messenger?.showSnackBar(
          SnackBar(content: Text(_errorText(l10n, error))),
        );
        return;
      }
      if (notice != null) {
        messenger?.showSnackBar(
          SnackBar(content: Text(_noticeText(l10n, notice))),
        );
      }
    }

    Future<void> run(Future<void> Function() action) async {
      await action();
      final next = ref.read(backupControllerProvider).value;
      if (next != null) report(next);
    }

    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.cloud_upload_outlined),
          title: Text(l10n.backupNow),
          enabled: !busy,
          onTap: () => run(() => controller.backupNow()),
        ),
        ListTile(
          leading: const Icon(Icons.cloud_download_outlined),
          title: Text(l10n.backupRestoreFromRemote),
          enabled: !busy,
          onTap: () => _pickAndRestore(context, ref),
        ),
        ListTile(
          leading: const Icon(Icons.save_alt_outlined),
          title: Text(l10n.backupExportLocal),
          enabled: !busy,
          onTap: () => run(() => controller.exportLocal()),
        ),
        ListTile(
          leading: const Icon(Icons.file_open_outlined),
          title: Text(l10n.backupImportLocal),
          enabled: !busy,
          onTap: () => _pickAndImport(context, ref),
        ),
      ],
    );
  }

  Future<void> _pickAndRestore(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context)!;
    final entries =
        ref.read(backupControllerProvider).value?.remoteEntries ??
        const <BackupEntry>[];
    if (entries.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.backupEmpty)));
      return;
    }
    final chosen = await _showEntryPicker(context, entries, l10n);
    if (chosen == null) return;
    if (!context.mounted) return;
    if (!await _confirmRestore(context, l10n)) return;
    final controller = ref.read(backupControllerProvider.notifier);
    await controller.restore(chosen);
    if (!context.mounted) return;
    _reportRestore(context, ref, l10n);
  }

  Future<void> _pickAndImport(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context)!;
    final entries =
        ref.read(backupControllerProvider).value?.localEntries ??
        const <BackupEntry>[];
    if (entries.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.backupEmpty)));
      return;
    }
    final chosen = await _showEntryPicker(context, entries, l10n);
    if (chosen == null) return;
    if (!context.mounted) return;
    if (!await _confirmRestore(context, l10n)) return;
    final controller = ref.read(backupControllerProvider.notifier);
    await controller.importLocal(chosen);
    if (!context.mounted) return;
    _reportRestore(context, ref, l10n);
  }

  void _reportRestore(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final next = ref.read(backupControllerProvider).value;
    if (next == null) return;
    final error = next.errorCode;
    if (error != null) {
      messenger?.showSnackBar(SnackBar(content: Text(_errorText(l10n, error))));
      return;
    }
    final result = next.lastRestore;
    if (result == null) return;
    final summary = l10n.backupRestoredSummary(
      result.tasks,
      result.remotes,
      result.excludeRules,
    );
    final missing = result.remotesMissingCredentials.length;
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          missing == 0
              ? '$summary · ${l10n.backupRestoreDone}'
              : '$summary · ${l10n.backupMissingCredentials(missing)}',
        ),
      ),
    );
  }

  Future<bool> _confirmRestore(
    BuildContext context,
    AppLocalizations l10n,
  ) async {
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

  Future<BackupEntry?> _showEntryPicker(
    BuildContext context,
    List<BackupEntry> entries,
    AppLocalizations l10n,
  ) => showModalBottomSheet<BackupEntry>(
    context: context,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final entry in entries)
            ListTile(
              key: Key('backup-entry-${entry.name}'),
              leading: Icon(
                entry.isAuto ? Icons.autorenew : Icons.inventory_2_outlined,
              ),
              title: Text(entry.name),
              subtitle: Text(_entrySubtitle(l10n, entry)),
              onTap: () => Navigator.of(context).pop(entry),
            ),
        ],
      ),
    ),
  );
}

class _HistorySection extends ConsumerWidget {
  const _HistorySection({required this.state});

  final BackupPageState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, l10n.backupHistoryTitle),
        if (state.remoteEntries.isEmpty)
          _emptyRow(context, l10n.backupEmpty)
        else
          for (final entry in state.remoteEntries)
            _EntryTile(
              entry: entry,
              onDelete: () => ref
                  .read(backupControllerProvider.notifier)
                  .deleteRemote(entry),
            ),
      ],
    );
  }
}

class _LocalSection extends ConsumerWidget {
  const _LocalSection({required this.state});

  final BackupPageState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, l10n.backupLocalTitle),
        if (state.localEntries.isEmpty)
          _emptyRow(context, l10n.backupEmpty)
        else
          for (final entry in state.localEntries)
            _EntryTile(
              entry: entry,
              onDelete: () => ref
                  .read(backupControllerProvider.notifier)
                  .deleteLocal(entry),
            ),
      ],
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({required this.entry, required this.onDelete});

  final BackupEntry entry;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ListTile(
      key: Key('backup-row-${entry.name}'),
      leading: Icon(
        entry.isAuto ? Icons.autorenew : Icons.inventory_2_outlined,
        color: Theme.of(context).colorScheme.primary,
      ),
      title: Text(entry.name),
      subtitle: Text(_entrySubtitle(l10n, entry)),
      trailing: IconButton(
        tooltip: l10n.delete,
        icon: const Icon(Icons.delete_outline),
        onPressed: onDelete,
      ),
    );
  }
}

Widget _sectionTitle(BuildContext context, String text) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
  child: Text(text, style: Theme.of(context).textTheme.labelLarge),
);

Widget _emptyRow(BuildContext context, String text) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
  child: Text(
    text,
    style: Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: Theme.of(context).colorScheme.outline),
  ),
);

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
