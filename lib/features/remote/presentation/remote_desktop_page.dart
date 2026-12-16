import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:win_drag_source/win_drag_source.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/format/byte_format.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/widgets/action_menu.dart';
import '../../../core/widgets/app_alert.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/hover_box_button.dart';
import '../../../core/widgets/labeled_action_button.dart';
import '../../../data/services/target_resolver.dart';
import '../../../data/verify/local_sync_snapshot_store.dart';
import '../../../domain/models/lan_device.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/remote_entry.dart';
import '../../../domain/models/remote_storage_quota.dart';
import '../../../domain/models/run_record.dart';
import '../../../domain/models/sync_direction.dart';
import '../../../domain/models/task.dart';
import '../../../domain/rules/path_utils.dart';
import '../../../domain/services/remote_service.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../common/path_picker.dart';
import '../../diff/application/diff_controller.dart';
import '../../profile/webdav/presentation/webdav_editor_page.dart';
import '../../progress/application/run_controller.dart';
import '../../progress/application/task_queue_controller.dart';
import '../../progress/application/transfer_tasks_controller.dart';
import '../application/drag_out_stager.dart';
import '../application/local_browser.dart';
import '../application/pane_prefs_store.dart';
import '../application/remote_browser.dart';
import '../application/remote_quota.dart';
import 'remote_properties_dialog.dart';

/// 桌面端远端页：左栏远端设备、右栏本地设备，双栏各自浏览与拖拽。
///
/// 移动端仍走原单栏 [RemotePage] 分支，本页只在桌面平台渲染。
class RemoteDesktopPage extends ConsumerStatefulWidget {
  const RemoteDesktopPage({super.key});

  @override
  ConsumerState<RemoteDesktopPage> createState() => _RemoteDesktopPageState();
}

enum _PaneSide { remote, local }

class _RemoteChoice {
  const _RemoteChoice({
    required this.id,
    required this.label,
    this.saved,
    this.live,
  });

  final String id;
  final String label;
  final RemoteConfig? saved;
  final LanDevice? live;

  bool get isUnaddedLan => saved == null && live != null;
}

/// 应用内拖拽的数据：来源栏 + 被拖条目。
class _PaneDragData {
  const _PaneDragData({
    required this.source,
    required this.entries,
    this.remote,
  });

  final _PaneSide source;
  final List<RemoteEntry> entries;

  /// 来源为左栏时对应的远端配置。
  final RemoteConfig? remote;
}

class _RemoteDesktopPageState extends ConsumerState<RemoteDesktopPage> {
  final DragOutStager _dragOutStager = const DragOutStager();
  final Set<String> _remoteSelection = {};
  final Set<String> _localSelection = {};
  final Map<String, GlobalKey> _remoteFolderKeys = {};
  final Map<String, GlobalKey> _localFolderKeys = {};

  ProviderSubscription<RemoteBrowserState>? _browserSub;
  bool _busy = false;
  bool _remoteOsHover = false;
  bool _localOsHover = false;
  String? _stagingName;
  String? _quickSyncTaskId;
  String? _quickSyncLabel;

  @override
  void initState() {
    super.initState();
    _browserSub = ref.listenManual<RemoteBrowserState>(remoteBrowserProvider, (
      previous,
      next,
    ) {
      if (previous?.remoteId == next.remoteId && previous?.path == next.path) {
        return;
      }
      final id = next.remoteId;
      if (id == null) return;
      unawaited(
        ref
            .read(remotePanePrefsProvider)
            .saveRemote(remoteId: id, path: next.path),
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_restoreRemoteSelection());
    });
  }

  @override
  void dispose() {
    _browserSub?.close();
    super.dispose();
  }

  Future<void> _restoreRemoteSelection() async {
    if (!mounted) return;
    final prefs = ref.read(remotePanePrefsProvider);
    final existing = ref.read(remoteBrowserProvider);
    if (existing.remoteId != null) {
      // 从差异页等入口已指定设备与路径：直接当作最后一次状态记住。
      await prefs.saveRemote(remoteId: existing.remoteId!, path: existing.path);
      return;
    }
    final saved = await prefs.loadRemote();
    if (!mounted || ref.read(remoteBrowserProvider).remoteId != null) return;
    List<RemoteConfig> remotes;
    try {
      remotes = await ref.read(remotesProvider.future);
    } on Object {
      return;
    }
    if (!mounted || ref.read(remoteBrowserProvider).remoteId != null) return;
    final usable = _savedRemotes(remotes);
    if (usable.isEmpty) return;
    RemoteConfig? pick;
    final savedId = saved.remoteId;
    if (savedId != null) {
      for (final remote in usable) {
        if (remote.id == savedId) {
          pick = remote;
          break;
        }
      }
    }
    pick ??= usable.first;
    final controller = ref.read(remoteBrowserProvider.notifier);
    controller.selectRemote(pick.id);
    if (pick.id == savedId && saved.path.isNotEmpty) {
      controller.enter(saved.path);
    } else {
      await prefs.saveRemote(remoteId: pick.id, path: '');
    }
  }

  List<RemoteConfig> _savedRemotes(List<RemoteConfig> remotes) => [
    for (final remote in remotes)
      if (remote.kind == RemoteKind.webdav ||
          (remote.kind == RemoteKind.lan && isUsableTargetConfig(remote)))
        remote,
  ];

  List<_RemoteChoice> _buildChoices(
    List<RemoteConfig> all,
    List<LanDevice> liveDevices,
  ) {
    final savedRemotes = _savedRemotes(all);
    final choices = <_RemoteChoice>[
      for (final remote in savedRemotes)
        _RemoteChoice(id: remote.id, label: remote.name, saved: remote),
    ];
    final seen = <String>{
      for (final remote in savedRemotes)
        if (remote.kind == RemoteKind.lan &&
            (remote.lan?.fingerprint.trim().isNotEmpty ?? false))
          remote.lan!.fingerprint.trim(),
    };
    for (final device in liveDevices) {
      final fp = device.fingerprint.trim();
      if (fp.isEmpty || !seen.add(fp)) continue;
      choices.add(
        _RemoteChoice(
          id: 'lan:$fp',
          label: device.alias.trim().isEmpty ? fp : device.alias.trim(),
          live: device,
        ),
      );
    }
    return choices;
  }

  RemoteConfig? _currentRemote(List<_RemoteChoice> choices, String? id) {
    if (id == null) return null;
    for (final choice in choices) {
      final saved = choice.saved;
      if (saved != null && saved.id == id) return saved;
    }
    return null;
  }

  List<RemoteEntry> _sorted(List<RemoteEntry> entries) =>
      [...entries]..sort((a, b) {
        if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

  GlobalKey _folderKey(Map<String, GlobalKey> store, String path) =>
      store.putIfAbsent(path, GlobalKey.new);

  String? _folderAt(Map<String, GlobalKey> keys, Offset globalPosition) {
    String? found;
    double smallest = double.infinity;
    for (final entry in keys.entries) {
      final box = entry.value.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (!rect.contains(globalPosition)) continue;
      final area = rect.width * rect.height;
      if (area <= smallest) {
        smallest = area;
        found = entry.key;
      }
    }
    return found;
  }

  void _alert(String message, {AppAlertKind kind = AppAlertKind.error}) {
    if (!mounted) return;
    unawaited(showAppAlert(context, message, kind: kind));
  }

  Future<bool> _mutate(String action, Future<void> Function() body) async {
    if (_busy) {
      _alert(
        AppLocalizations.of(context)!.remoteBusyHint,
        kind: AppAlertKind.warning,
      );
      return false;
    }
    setState(() => _busy = true);
    final l10n = AppLocalizations.of(context)!;
    try {
      await body();
      return true;
    } on AppError catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'remote.$action.failed',
        error,
        stack,
        {'code': error.code ?? ''},
      );
      _alert(l10n.remoteActionFailed(error.code ?? error.summary));
      return false;
    } on Object catch (error, stack) {
      AppLogger.instance.exception('ui', 'remote.$action.failed', error, stack);
      _alert(l10n.remoteActionFailed('$error'));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------------------------------------------------------------- 导航与选择

  void _enterRemote(String path) {
    setState(_remoteSelection.clear);
    ref.read(remoteBrowserProvider.notifier).enter(path);
  }

  Future<void> _enterLocal(String path) async {
    setState(_localSelection.clear);
    await ref.read(localPaneProvider.notifier).enter(path);
  }

  Future<void> _selectRemoteChoice(String id) async {
    List<RemoteConfig> remotes;
    try {
      remotes = await ref.read(remotesProvider.future);
    } on Object {
      return;
    }
    if (!mounted) return;
    _RemoteChoice? choice;
    for (final item in _buildChoices(
      remotes,
      ref.read(lanDevicesProvider).asData?.value ?? const [],
    )) {
      if (item.id == id) {
        choice = item;
        break;
      }
    }
    if (choice == null) return;
    if (!choice.isUnaddedLan) {
      setState(_remoteSelection.clear);
      ref.read(remoteBrowserProvider.notifier).selectRemote(id);
      return;
    }
    final saved = await Navigator.of(context, rootNavigator: true)
        .push<RemoteConfig>(
          MaterialPageRoute(
            builder: (_) => WebDavEditorPage(
              initialKind: RemoteKind.lan,
              initialLanDevice: choice!.live,
            ),
          ),
        );
    if (saved == null || !mounted) return;
    final refreshed = await ref.refresh(remotesProvider.future);
    if (!mounted) return;
    if (refreshed.any((remote) => remote.id == saved.id)) {
      setState(_remoteSelection.clear);
      ref.read(remoteBrowserProvider.notifier).selectRemote(saved.id);
    }
  }

  void _onRemoteTap(RemoteEntry entry) {
    final additive =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isShiftPressed;
    if (additive) {
      setState(() {
        if (!_remoteSelection.remove(entry.path)) {
          _remoteSelection.add(entry.path);
        }
      });
      return;
    }
    if (entry.isDirectory) {
      _enterRemote(entry.path);
      return;
    }
    setState(() {
      _remoteSelection
        ..clear()
        ..add(entry.path);
    });
  }

  void _onLocalTap(RemoteEntry entry) {
    final additive =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isShiftPressed;
    if (additive) {
      setState(() {
        if (!_localSelection.remove(entry.path)) {
          _localSelection.add(entry.path);
        }
      });
      return;
    }
    if (entry.isDirectory) {
      unawaited(_enterLocal(entry.path));
      return;
    }
    setState(() {
      _localSelection
        ..clear()
        ..add(entry.path);
    });
  }

  Future<void> _chooseLocalFolder(String current) async {
    final l10n = AppLocalizations.of(context)!;
    try {
      final picked = await ref
          .read(pathPickerProvider)
          .pickLocalDirectory(
            initial: current,
            confirmButtonText: l10n.remoteLocalPickFolder,
          );
      if (picked == null || !mounted) return;
      final normalized = normalizeLocalPath(picked);
      if (normalized.isNotEmpty) await _enterLocal(normalized);
    } on PathPickerUnavailable {
      _alert(l10n.pathPickerUnavailable, kind: AppAlertKind.warning);
    }
  }

  // ---------------------------------------------------------------- 刷新

  void _refreshRemote(RemoteConfig remote, String path) {
    if (!mounted) return;
    final location = (remoteId: remote.id, path: path);
    ref.read(remoteListingCacheProvider).invalidate(location);
    ref.invalidate(remoteListingProvider(location));
    ref.invalidate(remoteQuotaProvider(remote.id));
  }

  void _refreshLocal(String path) {
    if (!mounted) return;
    ref.invalidate(localListingProvider(path));
  }

  // ---------------------------------------------------------------- 远端操作

  Future<String?> _askName({
    required String title,
    required String label,
    required String confirmLabel,
    String initial = '',
    required String? Function(String name) validator,
  }) => showDialog<String>(
    context: context,
    builder: (_) => _NameDialog(
      title: title,
      label: label,
      confirmLabel: confirmLabel,
      initial: initial,
      validator: validator,
    ),
  );

  Future<void> _createRemoteFolder(RemoteConfig remote) async {
    final l10n = AppLocalizations.of(context)!;
    final browser = ref.read(remoteBrowserProvider);
    final entries =
        ref
            .read(
              remoteListingProvider((remoteId: remote.id, path: browser.path)),
            )
            .asData
            ?.value ??
        const <RemoteEntry>[];
    final existing = {for (final entry in entries) entry.name.toLowerCase()};
    final name = await _askName(
      title: l10n.remoteNewFolderTitle,
      label: l10n.remoteNewFolderLabel,
      confirmLabel: l10n.remoteNewFolder,
      validator: (value) => _validateFolderName(l10n, value, existing),
    );
    if (name == null || !mounted) return;
    final target = PathUtils.join(browser.path, name);
    final ok = await _mutate(
      'mkdir',
      () => ref.read(remoteServiceProvider).mkdir(remote, target),
    );
    if (ok && mounted) _refreshRemote(remote, browser.path);
  }

  String? _validateFolderName(
    AppLocalizations l10n,
    String raw,
    Set<String> existing,
  ) {
    final name = raw.trim();
    if (name.isEmpty) return l10n.folderNameRequired;
    if (name.contains('/') ||
        name.contains('\\') ||
        PathUtils.validateRelative(name) != null) {
      return l10n.folderNameInvalid;
    }
    if (existing.contains(name.toLowerCase())) return l10n.folderExists;
    return null;
  }

  Future<void> _createLocalFolder(String path) async {
    final l10n = AppLocalizations.of(context)!;
    final entries =
        ref.read(localListingProvider(path)).asData?.value ??
        const <RemoteEntry>[];
    final existing = {for (final entry in entries) entry.name.toLowerCase()};
    final name = await _askName(
      title: l10n.remoteNewFolderTitle,
      label: l10n.remoteNewFolderLabel,
      confirmLabel: l10n.remoteNewFolder,
      validator: (value) => _validateFolderName(l10n, value, existing),
    );
    if (name == null || !mounted) return;
    final target = localJoin(path, name);
    final ok = await _mutate('local.mkdir', () async {
      final type = await FileSystemEntity.type(target, followLinks: false);
      if (type != FileSystemEntityType.notFound) {
        throw AppError(
          AppErrorCategory.conflict,
          code: 'folder.exists',
          message: target,
        );
      }
      await Directory(target).create();
    });
    if (ok && mounted) _refreshLocal(path);
  }

  Future<void> _renameRemote(RemoteConfig remote, RemoteEntry entry) async {
    final l10n = AppLocalizations.of(context)!;
    final existing =
        ref
            .read(
              remoteListingProvider((
                remoteId: remote.id,
                path: ref.read(remoteBrowserProvider).path,
              )),
            )
            .asData
            ?.value ??
        const <RemoteEntry>[];
    final parent = PathUtils.segments(entry.path);
    final parentPath = parent.length <= 1
        ? ''
        : parent.sublist(0, parent.length - 1).join('/');
    final name = await _askName(
      title: l10n.remoteRenameTitle,
      label: l10n.remoteRenameLabel,
      confirmLabel: l10n.remoteRenameAction,
      initial: entry.name,
      validator: (value) => _validateRename(
        l10n,
        value,
        initial: entry.name,
        existing: {
          for (final item in existing)
            if (item.path != entry.path && item.name.toLowerCase() != '')
              item.name.toLowerCase(),
        },
      ),
    );
    if (name == null || name == entry.name || !mounted) return;
    final target = PathUtils.join(parentPath, name);
    final service = ref.read(remoteServiceProvider);
    final mover = service is RemoteFileMover
        ? service as RemoteFileMover
        : null;
    if (mover == null) {
      _alert(l10n.remoteActionUnsupported);
      return;
    }
    final ok = await _mutate(
      'rename',
      () => mover.move(remote, entry.path, target),
    );
    if (!ok || !mounted) return;
    setState(() => _remoteSelection.remove(entry.path));
    _refreshRemote(remote, ref.read(remoteBrowserProvider).path);
  }

  Future<void> _renameLocal(RemoteEntry entry) async {
    final l10n = AppLocalizations.of(context)!;
    final current = ref.read(localPaneProvider).asData?.value.path ?? '';
    final existing =
        ref.read(localListingProvider(current)).asData?.value ??
        const <RemoteEntry>[];
    final name = await _askName(
      title: l10n.remoteRenameTitle,
      label: l10n.remoteRenameLabel,
      confirmLabel: l10n.remoteRenameAction,
      initial: entry.name,
      validator: (value) => _validateRename(
        l10n,
        value,
        initial: entry.name,
        existing: {
          for (final item in existing)
            if (item.path != entry.path) item.name.toLowerCase(),
        },
      ),
    );
    if (name == null || name == entry.name || !mounted) return;
    final target = localJoin(localParent(entry.path) ?? '', name);
    final ok = await _mutate('local.rename', () {
      return moveLocalEntry(entry.path, target);
    });
    if (!ok || !mounted) return;
    setState(() => _localSelection.remove(entry.path));
    _refreshLocal(current);
  }

  String? _validateRename(
    AppLocalizations l10n,
    String raw, {
    required String initial,
    required Set<String> existing,
  }) {
    final name = raw.trim();
    if (name.isEmpty) return l10n.remoteRenameRequired;
    if (name.contains('/') ||
        name.contains('\\') ||
        PathUtils.validateRelative(name) != null) {
      return l10n.remoteNameInvalid;
    }
    if (name == initial) return null;
    if (existing.contains(name.toLowerCase())) return l10n.remoteNameExists;
    return null;
  }

  Future<void> _deleteRemotePaths(
    RemoteConfig remote,
    List<String> paths,
  ) async {
    if (paths.isEmpty) return;
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await _confirmDelete(
      title: l10n.remoteDeleteSelectedTitle,
      body: l10n.remoteDeleteSelectedBody(paths.length),
    );
    if (confirmed != true || !mounted) return;
    final service = ref.read(remoteServiceProvider);
    final remover = service is RemoteFileRemover
        ? service as RemoteFileRemover
        : null;
    if (remover == null) {
      _alert(l10n.remoteActionUnsupported);
      return;
    }
    final ok = await _mutate('delete', () async {
      for (final path in paths) {
        await remover.delete(remote, path);
      }
    });
    if (!ok || !mounted) return;
    setState(() => _remoteSelection.removeAll(paths));
    _refreshRemote(remote, ref.read(remoteBrowserProvider).path);
  }

  Future<void> _deleteLocalPaths(List<String> paths) async {
    if (paths.isEmpty) return;
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await _confirmDelete(
      title: l10n.remoteDeleteSelectedTitle,
      body: l10n.remoteLocalDeleteBody(paths.length),
    );
    if (confirmed != true || !mounted) return;
    final current = ref.read(localPaneProvider).asData?.value.path ?? '';
    final ok = await _mutate('local.delete', () async {
      for (final path in paths) {
        await deleteLocalEntry(path);
      }
    });
    if (!ok || !mounted) return;
    setState(() => _localSelection.removeAll(paths));
    _refreshLocal(current);
  }

  Future<bool?> _confirmDelete({required String title, required String body}) =>
      showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(AppLocalizations.of(dialogContext)!.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(AppLocalizations.of(dialogContext)!.delete),
            ),
          ],
        ),
      );

  Future<void> _openRemoteMenu(
    RemoteConfig remote,
    RemoteEntry entry,
    Offset globalPosition,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final value = await showActionPopup<String>(
      context,
      actions: [
        MenuAction(
          value: 'download',
          label: l10n.remoteDownload,
          icon: Icons.download_outlined,
        ),
        MenuAction(
          value: 'rename',
          label: l10n.remoteRename,
          icon: Icons.drive_file_rename_outline,
        ),
        MenuAction(
          value: 'properties',
          label: l10n.remoteProperties,
          icon: Icons.info_outline,
        ),
        MenuAction(
          value: 'delete',
          label: l10n.remoteDelete,
          icon: Icons.delete_outline,
          destructive: true,
        ),
      ],
      anchor: globalPosition + const Offset(6, -4),
    );
    if (value == null || !mounted) return;
    switch (value) {
      case 'download':
        await _downloadEntryToLocal(remote, entry);
      case 'rename':
        await _renameRemote(remote, entry);
      case 'properties':
        await RemotePropertiesDialog.show(
          context,
          remote: remote,
          entry: entry,
        );
      case 'delete':
        await _deleteRemotePaths(remote, [entry.path]);
    }
  }

  Future<void> _openLocalMenu(RemoteEntry entry, Offset globalPosition) async {
    final l10n = AppLocalizations.of(context)!;
    final value = await showActionPopup<String>(
      context,
      actions: [
        MenuAction(
          value: 'upload',
          label: l10n.remoteUpload,
          icon: Icons.upload_outlined,
        ),
        MenuAction(
          value: 'rename',
          label: l10n.remoteRename,
          icon: Icons.drive_file_rename_outline,
        ),
        MenuAction(
          value: 'delete',
          label: l10n.remoteDelete,
          icon: Icons.delete_outline,
          destructive: true,
        ),
      ],
      anchor: globalPosition + const Offset(6, -4),
    );
    if (value == null || !mounted) return;
    switch (value) {
      case 'upload':
        await _uploadLocalEntryToRemote(entry);
      case 'rename':
        await _renameLocal(entry);
      case 'delete':
        await _deleteLocalPaths([entry.path]);
    }
  }

  // ---------------------------------------------------------------- 传输

  Future<void> _downloadEntryToLocal(
    RemoteConfig remote,
    RemoteEntry entry,
  ) async {
    final localPath = ref.read(localPaneProvider).asData?.value.path;
    if (localPath == null || localPath.isEmpty) {
      _alert(
        AppLocalizations.of(context)!.remoteLocalLoading,
        kind: AppAlertKind.warning,
      );
      return;
    }
    await _startDownloadTask(remote, [entry], localPath);
  }

  Future<void> _startDownloadTask(
    RemoteConfig remote,
    List<RemoteEntry> entries,
    String targetDir,
  ) async {
    if (entries.isEmpty || targetDir.isEmpty) return;
    final l10n = AppLocalizations.of(context)!;
    final label = entries.length == 1
        ? entries.first.name
        : l10n.transferFileCount(entries.length);
    unawaited(() async {
      try {
        await ref
            .read(transferTasksProvider.notifier)
            .startDownload(
              remote: remote,
              entries: entries,
              targetDir: targetDir,
              label: label,
            );
      } on Object catch (error, stack) {
        AppLogger.instance.exception(
          'ui',
          'remote.download.failed',
          error,
          stack,
          {'remoteId': remote.id, 'target': targetDir},
        );
        if (mounted) {
          _alert(
            l10n.remoteActionFailed(
              error is AppError ? (error.code ?? error.summary) : '$error',
            ),
          );
        }
      } finally {
        if (mounted) _refreshLocal(targetDir);
      }
    }());
  }

  Future<void> _uploadLocalEntryToRemote(RemoteEntry entry) async {
    final l10n = AppLocalizations.of(context)!;
    final browser = ref.read(remoteBrowserProvider);
    final choices = _buildChoices(
      ref.read(remotesProvider).asData?.value ?? const [],
      ref.read(lanDevicesProvider).asData?.value ?? const [],
    );
    final current = _currentRemote(choices, browser.remoteId);
    if (current == null) {
      _alert(l10n.remoteSelectDevice, kind: AppAlertKind.warning);
      return;
    }
    await _uploadLocalPathsToRemote(current, [entry.path], browser.path);
  }

  Future<void> _uploadLocalPathsToRemote(
    RemoteConfig remote,
    List<String> localPaths,
    String remoteDir,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    if (localPaths.isEmpty) return;
    if (_busy) {
      _alert(l10n.remoteBusyHint, kind: AppAlertKind.warning);
      return;
    }
    final service = ref.read(remoteServiceProvider);
    final uploads = <({String local, String remote})>[];
    final dirs = <String>{};
    try {
      Future<void> walk(String localPath, String remotePath) async {
        final type = await FileSystemEntity.type(localPath, followLinks: false);
        if (type == FileSystemEntityType.directory) {
          dirs.add(remotePath);
          await for (final child in Directory(
            localPath,
          ).list(followLinks: false)) {
            final name = localBasename(child.path);
            if (name.isEmpty) continue;
            await walk(child.path, PathUtils.join(remotePath, name));
          }
        } else if (type == FileSystemEntityType.file) {
          uploads.add((local: localPath, remote: remotePath));
        }
      }

      for (final raw in localPaths) {
        final normalized = normalizeLocalPath(raw);
        final name = localBasename(normalized);
        if (name.isEmpty) continue;
        await walk(normalized, PathUtils.join(remoteDir, name));
      }
      if (!mounted) return;
      setState(() => _busy = true);
      final orderedDirs = dirs.toList()
        ..sort(
          (a, b) =>
              PathUtils.segments(a).length
                  .compareTo(PathUtils.segments(b).length),
        );
      for (final dir in orderedDirs) {
        await service.mkdir(remote, dir);
      }
    } on AppError catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'remote.upload.prepareFailed',
        error,
        stack,
        {'code': error.code ?? ''},
      );
      if (mounted) {
        setState(() => _busy = false);
        _alert(l10n.remoteActionFailed(error.code ?? error.summary));
      }
      return;
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'remote.upload.prepareFailed',
        error,
        stack,
      );
      if (mounted) {
        setState(() => _busy = false);
        _alert(l10n.remoteActionFailed('$error'));
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (uploads.isEmpty) {
      _refreshRemote(remote, remoteDir);
      return;
    }
    final label = uploads.length == 1
        ? localBasename(uploads.first.local)
        : l10n.transferFileCount(uploads.length);
    unawaited(() async {
      try {
        await ref
            .read(transferTasksProvider.notifier)
            .startUpload(
              remote: remote,
              files: uploads,
              targetDir: remoteDir,
              label: label,
            );
      } on Object catch (error, stack) {
        AppLogger.instance.exception(
          'ui',
          'remote.upload.failed',
          error,
          stack,
          {'remoteId': remote.id, 'target': remoteDir},
        );
        if (mounted) {
          _alert(
            l10n.remoteActionFailed(
              error is AppError ? (error.code ?? error.summary) : '$error',
            ),
          );
        }
      } finally {
        if (mounted) _refreshRemote(remote, remoteDir);
      }
    }());
  }

  Future<void> _copyLocalPathsIntoTarget(
    String targetDir,
    List<String> sourcePaths,
  ) async {
    if (sourcePaths.isEmpty || targetDir.isEmpty) return;
    final ok = await _mutate('local.copy', () async {
      for (final raw in sourcePaths) {
        final source = normalizeLocalPath(raw);
        final name = localBasename(source);
        if (name.isEmpty) continue;
        final target = localJoin(targetDir, name);
        if (PathUtils.samePath(source, target)) continue;
        if (PathUtils.isWithin(targetDir, source)) continue;
        await copyLocalEntry(source, target);
      }
    });
    if (ok && mounted) _refreshLocal(targetDir);
  }

  // ---------------------------------------------------------------- 拖拽处理

  Future<void> _handlePaneDrop({
    required _PaneSide targetSide,
    required String targetDir,
    required _PaneDragData data,
    required bool ontoFolder,
  }) async {
    if (data.entries.isEmpty) return;
    if (data.source == targetSide) {
      await _moveWithinPane(targetSide, targetDir, data);
      return;
    }
    if (data.source == _PaneSide.remote) {
      final remote = data.remote;
      if (remote == null) return;
      await _startDownloadTask(remote, data.entries, targetDir);
      return;
    }
    // 本地 → 远端。
    final browser = ref.read(remoteBrowserProvider);
    final choices = _buildChoices(
      ref.read(remotesProvider).asData?.value ?? const [],
      ref.read(lanDevicesProvider).asData?.value ?? const [],
    );
    final current = _currentRemote(choices, browser.remoteId);
    if (current == null) {
      _alert(
        AppLocalizations.of(context)!.remoteSelectDevice,
        kind: AppAlertKind.warning,
      );
      return;
    }
    await _uploadLocalPathsToRemote(current, [
      for (final entry in data.entries) entry.path,
    ], targetDir);
  }

  Future<void> _moveWithinPane(
    _PaneSide side,
    String targetDir,
    _PaneDragData data,
  ) async {
    if (targetDir.isEmpty) return;
    if (side == _PaneSide.remote) {
      final remote = data.remote;
      if (remote == null) return;
      final service = ref.read(remoteServiceProvider);
      final mover = service is RemoteFileMover
          ? service as RemoteFileMover
          : null;
      if (mover == null) {
        _alert(AppLocalizations.of(context)!.remoteActionUnsupported);
        return;
      }
      final currentPath = ref.read(remoteBrowserProvider).path;
      final moves = <({String from, String to})>[];
      for (final entry in data.entries) {
        if (PathUtils.samePath(entry.path, targetDir)) continue;
        if (PathUtils.isWithin(targetDir, entry.path)) continue;
        final name = PathUtils.segments(entry.path).last;
        final target = PathUtils.join(targetDir, name);
        if (PathUtils.samePath(entry.path, target)) continue;
        moves.add((from: entry.path, to: target));
      }
      if (moves.isEmpty) return;
      final ok = await _mutate('move', () async {
        for (final move in moves) {
          await mover.move(remote, move.from, move.to);
        }
      });
      if (!ok || !mounted) return;
      setState(_remoteSelection.clear);
      _refreshRemote(remote, currentPath);
      _refreshRemote(remote, targetDir);
      return;
    }
    final currentPath = ref.read(localPaneProvider).asData?.value.path ?? '';
    final moves = <({String from, String to})>[];
    for (final entry in data.entries) {
      if (PathUtils.samePath(entry.path, targetDir)) continue;
      if (PathUtils.isWithin(targetDir, entry.path)) continue;
      final name = localBasename(entry.path);
      final target = localJoin(targetDir, name);
      if (PathUtils.samePath(entry.path, target)) continue;
      moves.add((from: entry.path, to: target));
    }
    if (moves.isEmpty) return;
    final ok = await _mutate('local.move', () async {
      for (final move in moves) {
        await moveLocalEntry(move.from, move.to);
      }
    });
    if (!ok || !mounted) return;
    setState(_localSelection.clear);
    _refreshLocal(currentPath);
    _refreshLocal(targetDir);
  }

  Future<DragPayload?> _stageRemoteForDragOut(
    RemoteConfig? remote,
    RemoteEntry entry,
  ) async {
    if (remote == null) return null;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _stagingName = entry.name);
    try {
      final path = await _dragOutStager.stageRemoteEntry(
        service: ref.read(remoteServiceProvider),
        remote: remote,
        entry: entry,
      );
      return FilePayload(path);
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'remote.dragOut.failed',
        error,
        stack,
        {'remoteId': remote.id, 'path': entry.path},
      );
      if (mounted) {
        _alert(
          l10n.remoteActionFailed(
            error is AppError ? (error.code ?? error.summary) : '$error',
          ),
        );
      }
      return null;
    } finally {
      if (mounted) setState(() => _stagingName = null);
    }
  }

  String _osPath(String path) =>
      Platform.isWindows ? path.replaceAll('/', r'\') : path;

  Future<void> _handleOsDropRemote(
    RemoteConfig? current,
    String targetDir,
    List<String> paths,
  ) async {
    if (paths.isEmpty) return;
    if (current == null) {
      _alert(
        AppLocalizations.of(context)!.remoteSelectDevice,
        kind: AppAlertKind.warning,
      );
      return;
    }
    await _uploadLocalPathsToRemote(current, paths, targetDir);
  }

  // ---------------------------------------------------------------- 同步

  Future<void> _runPaneSync({
    required bool toLocal,
    RemoteConfig? current,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    if (_quickSyncTaskId != null || _busy) {
      _alert(l10n.remoteBusyHint, kind: AppAlertKind.warning);
      return;
    }
    if (current == null || !isUsableTargetConfig(current)) {
      _alert(l10n.remoteSelectDevice, kind: AppAlertKind.warning);
      return;
    }
    final localPath = ref.read(localPaneProvider).asData?.value.path;
    if (localPath == null || localPath.isEmpty) {
      _alert(l10n.remoteLocalLoading, kind: AppAlertKind.warning);
      return;
    }
    final queue = ref.read(taskQueueProvider);
    if (ref.read(runControllerProvider).running || queue.items.isNotEmpty) {
      _alert(l10n.remotePaneSyncBusy, kind: AppAlertKind.warning);
      return;
    }
    final browser = ref.read(remoteBrowserProvider);
    final remotePath = browser.path;
    final remoteLabel =
        '${current.name}${remotePath.isEmpty ? '' : '/$remotePath'}';
    final source = toLocal ? remoteLabel : localPath;
    final target = toLocal ? localPath : remoteLabel;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.remotePaneSyncConfirmTitle),
        content: Text(l10n.remotePaneSyncConfirmBody(source, target)),
        actions: [
          TextButton(
            key: const Key('remote-sync-confirm-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('remote-sync-confirm-ok'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.alertOk),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final now = DateTime.now();
    final task = Task(
      id: 'pane-sync-${now.microsecondsSinceEpoch.toRadixString(36)}',
      name: toLocal ? l10n.remotePaneSyncToLocal : l10n.remotePaneSyncToRemote,
      direction: toLocal
          ? SyncDirection.remoteToLocalSync
          : SyncDirection.localToRemoteSync,
      mode: TransferMode.direct,
      checksum: syncChecksumPolicy,
      local: LocalRoot.path(localPath),
      remote: current.kind == RemoteKind.lan
          ? LanTarget(deviceId: current.id, path: remotePath)
          : WebDavTarget(remoteId: current.id, path: remotePath),
      deleteGuardEnabled: true,
      maxDelete: 500,
      modifyWindow: const Duration(seconds: 1),
      createdAt: now,
      updatedAt: now,
    );
    final errors = task.validate();
    if (errors.isNotEmpty) {
      _alert(l10n.remoteActionFailed(errors.join(', ')));
      return;
    }
    final label = task.name;
    setState(() {
      _quickSyncTaskId = task.id;
      _quickSyncLabel = label;
    });
    final controller = ref.read(runControllerProvider.notifier);
    final service = ref.read(remoteServiceProvider);
    try {
      final store = await LocalSyncSnapshotStore.forTarget(
        config: current,
        targetPath: remotePath,
        service: service,
      );
      var hasSnapshot = true;
      try {
        await store.load();
      } on AppError catch (error) {
        if (error.code == 'snapshot.notFound') {
          hasSnapshot = false;
        } else {
          rethrow;
        }
      }
      if (!mounted) return;
      if (!hasSnapshot) {
        await adoptTargetAsSnapshot(ref, task);
      }
      if (!mounted) return;
      await controller.start(task);
      final state = ref.read(runControllerProvider);
      final status = state.record?.status;
      final code = state.record?.error?.code ?? state.errorCode;
      final cancelled =
          status == RunStatus.cancelled || code == 'run.cancelled';
      if (mounted &&
          !cancelled &&
          (status == RunStatus.failed ||
              status == RunStatus.partial ||
              code != null)) {
        _alert(l10n.remoteActionFailed(code ?? status?.name ?? 'run.failed'));
      }
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'remote.paneSync.failed',
        error,
        stack,
        {'taskId': task.id, 'toLocal': toLocal},
      );
      if (mounted) {
        _alert(
          l10n.remoteActionFailed(
            error is AppError ? (error.code ?? error.summary) : '$error',
          ),
        );
      }
    } finally {
      if (mounted) {
        _refreshRemote(current, remotePath);
        _refreshLocal(localPath);
        setState(() {
          _quickSyncTaskId = null;
          _quickSyncLabel = null;
        });
      }
    }
  }

  // ---------------------------------------------------------------- 系统上传

  Future<void> _uploadFromSystemToRemote(
    RemoteConfig remote,
    BuildContext anchorContext,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final browser = ref.read(remoteBrowserProvider);
    final box = anchorContext.findRenderObject() as RenderBox?;
    final choice = await showActionMenu<String>(
      context,
      actions: [
        MenuAction(
          value: 'files',
          label: l10n.remoteUploadFiles,
          icon: Icons.insert_drive_file_outlined,
        ),
        MenuAction(
          value: 'folder',
          label: l10n.remoteUploadFolder,
          icon: Icons.folder_outlined,
        ),
      ],
      globalAnchor: menuAnchorBelow(box),
    );
    if (choice == null || !mounted) return;
    final paths = <String>[];
    if (choice == 'files') {
      final picked = await openFiles();
      for (final file in picked) {
        paths.add(file.path);
      }
    } else {
      final dir = await getDirectoryPath();
      if (dir != null) paths.add(dir);
    }
    if (!mounted) return;
    if (paths.isEmpty) {
      _alert(l10n.remoteUploadEmpty, kind: AppAlertKind.warning);
      return;
    }
    await _uploadLocalPathsToRemote(remote, paths, browser.path);
  }

  // ---------------------------------------------------------------- 构建界面

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final remotesAsync = ref.watch(remotesProvider);
    final liveDevices =
        ref.watch(lanDevicesProvider).asData?.value ?? const <LanDevice>[];
    final allRemotes = remotesAsync.asData?.value ?? const <RemoteConfig>[];
    final choices = _buildChoices(allRemotes, liveDevices);
    final browser = ref.watch(remoteBrowserProvider);
    final current = _currentRemote(choices, browser.remoteId);
    final localAsync = ref.watch(localPaneProvider);
    final localPath = localAsync.asData?.value.path;

    return SafeArea(
      top: true,
      bottom: false,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (event) {
          if (event.buttons & kBackMouseButton == 0) return;
          final segments = PathUtils.segments(
            ref.read(remoteBrowserProvider).path,
          );
          if (segments.isEmpty) return;
          _enterRemote(segments.sublist(0, segments.length - 1).join('/'));
        },
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _topBar(l10n, current, localPath),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _buildRemotePane(
                        l10n,
                        theme,
                        remotesAsync,
                        choices,
                        current,
                        browser,
                      ),
                    ),
                    const VerticalDivider(width: 1, thickness: 1),
                    Expanded(
                      child: _buildLocalPane(
                        l10n,
                        theme,
                        localAsync,
                        localPath,
                      ),
                    ),
                  ],
                ),
              ),
              if (_quickSyncTaskId != null)
                _PaneSyncProgress(
                  taskId: _quickSyncTaskId!,
                  label: _quickSyncLabel ?? '',
                ),
              if (_stagingName != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  color: theme.colorScheme.surfaceContainerHigh,
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l10n.remotePreparingDrag(_stagingName!),
                          style: theme.textTheme.bodySmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar(
    AppLocalizations l10n,
    RemoteConfig? current,
    String? localPath,
  ) {
    final theme = Theme.of(context);
    final canSync =
        !_busy &&
        _quickSyncTaskId == null &&
        current != null &&
        isUsableTargetConfig(current) &&
        localPath != null &&
        localPath.isNotEmpty;
    return Container(
      key: const Key('remote-top-bar'),
      height: 56,
      padding: const EdgeInsets.only(left: 16, right: 12),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: theme.colorScheme.outlineVariant, width: 1),
        ),
      ),
      child: Row(
        children: [
          Text(l10n.navRemote, style: theme.textTheme.titleMedium),
          const Spacer(),
          LabeledActionButton(
            key: const Key('remote-sync-to-local'),
            icon: Icons.arrow_forward,
            label: l10n.remotePaneSyncToLocal,
            onPressed: canSync
                ? () => unawaited(_runPaneSync(toLocal: true, current: current))
                : null,
          ),
          const SizedBox(width: 8),
          LabeledActionButton(
            key: const Key('remote-sync-to-remote'),
            icon: Icons.arrow_back,
            label: l10n.remotePaneSyncToRemote,
            onPressed: canSync
                ? () =>
                      unawaited(_runPaneSync(toLocal: false, current: current))
                : null,
          ),
        ],
      ),
    );
  }

  Widget _buildRemotePane(
    AppLocalizations l10n,
    ThemeData theme,
    AsyncValue<List<RemoteConfig>> remotesAsync,
    List<_RemoteChoice> choices,
    RemoteConfig? current,
    RemoteBrowserState browser,
  ) {
    final location = current == null
        ? null
        : (remoteId: current.id, path: browser.path);
    final listingAsync = location == null
        ? null
        : ref.watch(remoteListingProvider(location));
    final entries = listingAsync?.asData?.value ?? const <RemoteEntry>[];
    final sorted = _sorted(entries);
    final quota = current != null && browser.path.isEmpty
        ? ref.watch(remoteQuotaProvider(current.id)).asData?.value
        : null;

    final paneContent = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              Expanded(child: _deviceDropdown(l10n, theme, choices, current)),
            ],
          ),
        ),
        _remoteBreadcrumbBar(l10n, current, browser, sorted),
        const Divider(height: 1),
        _columnHeader(l10n, theme),
        Expanded(
          child: current == null
              ? (remotesAsync.isLoading && choices.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : (_remotesAsyncError(remotesAsync) ??
                          EmptyState(
                            icon: Icons.devices_outlined,
                            title: l10n.remoteSelectDeviceTitle,
                            body: l10n.remoteSelectDeviceHint,
                            actionLabel: l10n.addRemote,
                            onAction: () => context.push('/remote/edit'),
                          )))
              : listingAsync!.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (error, _) => _errorBody(
                    l10n,
                    error,
                    () => _refreshRemote(current, browser.path),
                  ),
                  data: (_) {
                    if (sorted.isEmpty) {
                      return _paneDropArea(
                        side: _PaneSide.remote,
                        targetDir: browser.path,
                        child: Center(
                          child: Text(
                            l10n.remoteDirEmpty,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      );
                    }
                    return _paneDropArea(
                      side: _PaneSide.remote,
                      targetDir: browser.path,
                      child: ListView.separated(
                        itemCount: sorted.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 1,
                          thickness: 1,
                          color: theme.colorScheme.outlineVariant.withAlpha(90),
                        ),
                        itemBuilder: (context, index) {
                          final entry = sorted[index];
                          final dragEntries =
                              _remoteSelection.contains(entry.path)
                              ? sorted
                                    .where(
                                      (item) =>
                                          _remoteSelection.contains(item.path),
                                    )
                                    .toList()
                              : [entry];
                          final row = _PaneEntryRow(
                            key: Key('remote-row-${entry.path}'),
                            l10n: l10n,
                            entry: entry,
                            isRemote: true,
                            selected: _remoteSelection.contains(entry.path),
                            onTap: () => _onRemoteTap(entry),
                            onMenu: (position) => unawaited(
                              _openRemoteMenu(current, entry, position),
                            ),
                            onTransfer: () => unawaited(
                              _downloadEntryToLocal(current, entry),
                            ),
                            onRename: () =>
                                unawaited(_renameRemote(current, entry)),
                            onDelete: () => unawaited(
                              _deleteRemotePaths(current, [entry.path]),
                            ),
                            dragData: _PaneDragData(
                              source: _PaneSide.remote,
                              entries: dragEntries,
                              remote: current,
                            ),
                            onDropOnFolder: entry.isDirectory
                                ? (data) => _handlePaneDrop(
                                    targetSide: _PaneSide.remote,
                                    targetDir: entry.path,
                                    data: data,
                                    ontoFolder: true,
                                  )
                                : null,
                            dragPayloadProvider: () =>
                                _stageRemoteForDragOut(current, entry),
                          );
                          if (!entry.isDirectory) return row;
                          return KeyedSubtree(
                            key: _folderKey(_remoteFolderKeys, entry.path),
                            child: row,
                          );
                        },
                      ),
                    );
                  },
                ),
        ),
        if (quota != null) _quotaFooter(l10n, theme, quota),
        _statusFooter(
          l10n,
          theme,
          entries: entries,
          selectedCount: _remoteSelection.length,
          onClearSelection: () => setState(_remoteSelection.clear),
        ),
      ],
    );

    return _PaneDropFrame(
      osHover: _remoteOsHover,
      busy: _busy,
      child: DropTarget(
        enable: true,
        onDragEntered: (_) {
          if (mounted) setState(() => _remoteOsHover = true);
        },
        onDragExited: (_) {
          if (mounted) setState(() => _remoteOsHover = false);
        },
        onDragDone: (details) {
          if (mounted) setState(() => _remoteOsHover = false);
          final paths = [
            for (final file in details.files)
              if (file.path.trim().isNotEmpty) file.path,
          ];
          if (paths.isEmpty) return;
          final folder = _folderAt(_remoteFolderKeys, details.globalPosition);
          unawaited(
            _handleOsDropRemote(current, folder ?? browser.path, paths),
          );
        },
        child: paneContent,
      ),
    );
  }

  Widget? _remotesAsyncError(AsyncValue<List<RemoteConfig>> remotesAsync) {
    if (!remotesAsync.hasError) return null;
    final l10n = AppLocalizations.of(context)!;
    return _errorBody(
      l10n,
      remotesAsync.error!,
      () => ref.invalidate(remotesProvider),
    );
  }

  Widget _deviceDropdown(
    AppLocalizations l10n,
    ThemeData theme,
    List<_RemoteChoice> choices,
    RemoteConfig? current,
  ) {
    return Container(
      height: 32,
      padding: const EdgeInsets.only(left: 10, right: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(150),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: current?.id,
          hint: Text(
            l10n.remoteSelectDevice,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          isExpanded: true,
          isDense: true,
          borderRadius: BorderRadius.circular(6),
          icon: Icon(
            Icons.arrow_drop_down,
            size: 20,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          style: theme.textTheme.bodyMedium,
          items: [
            for (final choice in choices)
              DropdownMenuItem(
                value: choice.id,
                child: Text(
                  choice.isUnaddedLan
                      ? '${choice.label} · ${l10n.remoteLanUnadded}'
                      : choice.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (id) {
            if (id != null) unawaited(_selectRemoteChoice(id));
          },
        ),
      ),
    );
  }

  Widget _remoteBreadcrumbBar(
    AppLocalizations l10n,
    RemoteConfig? current,
    RemoteBrowserState browser,
    List<RemoteEntry> entries,
  ) {
    final theme = Theme.of(context);
    final segments = PathUtils.segments(browser.path);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _CrumbButton(
                    icon: Icons.home_outlined,
                    label: l10n.remoteHome,
                    active: segments.isEmpty,
                    onTap: () => _enterRemote(''),
                  ),
                  for (var index = 0; index < segments.length; index++) ...[
                    Icon(
                      Icons.chevron_right,
                      size: 16,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    _CrumbButton(
                      label: segments[index],
                      active: index == segments.length - 1,
                      onTap: () =>
                          _enterRemote(segments.take(index + 1).join('/')),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          HoverBoxButton(
            key: const Key('remote-new-folder'),
            icon: Icons.create_new_folder_outlined,
            tooltip: l10n.newFolder,
            size: 28,
            iconSize: 16,
            radius: 6,
            onPressed: _busy || current == null
                ? null
                : () => unawaited(_createRemoteFolder(current)),
          ),
          const SizedBox(width: 4),
          Builder(
            builder: (buttonContext) => HoverBoxButton(
              key: const Key('remote-upload'),
              icon: Icons.upload_file_outlined,
              tooltip: l10n.remoteUpload,
              size: 28,
              iconSize: 16,
              radius: 6,
              onPressed: _busy || current == null
                  ? null
                  : () => unawaited(
                      _uploadFromSystemToRemote(current, buttonContext),
                    ),
            ),
          ),
          const SizedBox(width: 4),
          HoverBoxButton(
            key: const Key('remote-refresh'),
            icon: Icons.refresh,
            tooltip: l10n.refresh,
            size: 28,
            iconSize: 16,
            radius: 6,
            onPressed: current == null
                ? null
                : () => _refreshRemote(current, browser.path),
          ),
        ],
      ),
    );
  }

  Widget _buildLocalPane(
    AppLocalizations l10n,
    ThemeData theme,
    AsyncValue<LocalPaneState> localAsync,
    String? localPath,
  ) {
    final entries = localPath == null
        ? const <RemoteEntry>[]
        : ref.watch(localListingProvider(localPath)).asData?.value ??
              const <RemoteEntry>[];
    final sorted = _sorted(entries);
    final parent = localPath == null ? null : localParent(localPath);

    return _PaneDropFrame(
      osHover: _localOsHover,
      busy: _busy,
      child: DropTarget(
        enable: true,
        onDragEntered: (_) {
          if (mounted) setState(() => _localOsHover = true);
        },
        onDragExited: (_) {
          if (mounted) setState(() => _localOsHover = false);
        },
        onDragDone: (details) {
          if (mounted) setState(() => _localOsHover = false);
          final paths = [
            for (final file in details.files)
              if (file.path.trim().isNotEmpty) file.path,
          ];
          if (paths.isEmpty || localPath == null) return;
          final folder = _folderAt(_localFolderKeys, details.globalPosition);
          unawaited(_copyLocalPathsIntoTarget(folder ?? localPath, paths));
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      message: l10n.remoteLocalPickFolder,
                      waitDuration: const Duration(milliseconds: 500),
                      child: InkWell(
                        key: const Key('remote-local-device'),
                        borderRadius: BorderRadius.circular(6),
                        onTap: localPath == null
                            ? null
                            : () => unawaited(_chooseLocalFolder(localPath)),
                        child: Container(
                          height: 32,
                          padding: const EdgeInsets.only(left: 10, right: 4),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerHighest
                                .withAlpha(150),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: theme.colorScheme.outlineVariant,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.computer_outlined,
                                size: 16,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  l10n.remotePaneLocalDevice,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                              Icon(
                                Icons.arrow_drop_down,
                                size: 20,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _localBreadcrumbBar(l10n, theme, localPath, parent, sorted),
            const Divider(height: 1),
            _columnHeader(l10n, theme),
            Expanded(
              child: localAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => _errorBody(
                  l10n,
                  error,
                  () => ref.invalidate(localPaneProvider),
                ),
                data: (_) {
                  final path = localAsync.asData?.value.path;
                  if (path == null || path.isEmpty) {
                    return _errorBody(
                      l10n,
                      const AppError(
                        AppErrorCategory.disk,
                        code: 'local.path.empty',
                      ),
                      () => ref.invalidate(localPaneProvider),
                    );
                  }
                  final listing = ref.watch(localListingProvider(path));
                  return listing.when(
                    loading: () => Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 12),
                          Text(
                            l10n.remoteLocalLoading,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    error: (error, _) =>
                        _errorBody(l10n, error, () => _refreshLocal(path)),
                    data: (list) {
                      final rows = _sorted(list);
                      if (rows.isEmpty) {
                        return _paneDropArea(
                          side: _PaneSide.local,
                          targetDir: path,
                          child: Center(
                            child: Text(
                              l10n.remoteDirEmpty,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        );
                      }
                      return _paneDropArea(
                        side: _PaneSide.local,
                        targetDir: path,
                        child: ListView.separated(
                          itemCount: rows.length,
                          separatorBuilder: (_, _) => Divider(
                            height: 1,
                            thickness: 1,
                            color: theme.colorScheme.outlineVariant.withAlpha(
                              90,
                            ),
                          ),
                          itemBuilder: (context, index) {
                            final entry = rows[index];
                            final dragEntries =
                                _localSelection.contains(entry.path)
                                ? rows
                                      .where(
                                        (item) =>
                                            _localSelection.contains(item.path),
                                      )
                                      .toList()
                                : [entry];
                            final row = _PaneEntryRow(
                              key: Key('local-row-${entry.path}'),
                              l10n: l10n,
                              entry: entry,
                              isRemote: false,
                              selected: _localSelection.contains(entry.path),
                              onTap: () => _onLocalTap(entry),
                              onMenu: (position) =>
                                  unawaited(_openLocalMenu(entry, position)),
                              onTransfer: () =>
                                  unawaited(_uploadLocalEntryToRemote(entry)),
                              onRename: () => unawaited(_renameLocal(entry)),
                              onDelete: () =>
                                  unawaited(_deleteLocalPaths([entry.path])),
                              dragData: _PaneDragData(
                                source: _PaneSide.local,
                                entries: dragEntries,
                              ),
                              dragPayload: FilePayload(_osPath(entry.path)),
                              onDropOnFolder: entry.isDirectory
                                  ? (data) => _handlePaneDrop(
                                      targetSide: _PaneSide.local,
                                      targetDir: entry.path,
                                      data: data,
                                      ontoFolder: true,
                                    )
                                  : null,
                            );
                            if (!entry.isDirectory) return row;
                            return KeyedSubtree(
                              key: _folderKey(_localFolderKeys, entry.path),
                              child: row,
                            );
                          },
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            _statusFooter(
              l10n,
              theme,
              entries: entries,
              selectedCount: _localSelection.length,
              onClearSelection: () => setState(_localSelection.clear),
            ),
          ],
        ),
      ),
    );
  }

  Widget _localBreadcrumbBar(
    AppLocalizations l10n,
    ThemeData theme,
    String? path,
    String? parent,
    List<RemoteEntry> entries,
  ) {
    final crumbs = path == null
        ? const <({String label, String path})>[]
        : localCrumbs(path);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 8, 4),
      child: Row(
        children: [
          HoverBoxButton(
            key: const Key('local-up'),
            icon: Icons.arrow_upward,
            tooltip: l10n.remoteLocalUp,
            size: 28,
            iconSize: 16,
            radius: 6,
            onPressed: path == null || parent == null
                ? null
                : () => unawaited(_enterLocal(parent)),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var index = 0; index < crumbs.length; index++) ...[
                    if (index > 0)
                      Icon(
                        Icons.chevron_right,
                        size: 16,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    _CrumbButton(
                      label: crumbs[index].label,
                      active: index == crumbs.length - 1,
                      onTap: () => unawaited(_enterLocal(crumbs[index].path)),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          HoverBoxButton(
            key: const Key('local-new-folder'),
            icon: Icons.create_new_folder_outlined,
            tooltip: l10n.newFolder,
            size: 28,
            iconSize: 16,
            radius: 6,
            onPressed: _busy || path == null
                ? null
                : () => unawaited(_createLocalFolder(path)),
          ),
          const SizedBox(width: 4),
          HoverBoxButton(
            key: const Key('local-refresh'),
            icon: Icons.refresh,
            tooltip: l10n.refresh,
            size: 28,
            iconSize: 16,
            radius: 6,
            onPressed: path == null ? null : () => _refreshLocal(path),
          ),
        ],
      ),
    );
  }

  /// 面板内容外层的应用内拖放目标：落到空白处即放进当前目录。
  Widget _paneDropArea({
    required _PaneSide side,
    required String targetDir,
    required Widget child,
  }) {
    return DragTarget<_PaneDragData>(
      onWillAcceptWithDetails: (details) =>
          !_busy && details.data.entries.isNotEmpty,
      onAcceptWithDetails: (details) {
        unawaited(
          _handlePaneDrop(
            targetSide: side,
            targetDir: targetDir,
            data: details.data,
            ontoFolder: false,
          ),
        );
      },
      builder: (context, candidate, rejected) => DecoratedBox(
        decoration: BoxDecoration(
          color: candidate.isNotEmpty
              ? Theme.of(context).colorScheme.primary.withAlpha(12)
              : Colors.transparent,
        ),
        child: child,
      ),
    );
  }

  Widget _errorBody(AppLocalizations l10n, Object error, VoidCallback onRetry) {
    return EmptyState(
      icon: Icons.error_outline,
      title: l10n.loadFailed,
      body: error is AppError ? error.summary : '$error',
      actionLabel: l10n.retry,
      onAction: onRetry,
    );
  }

  Widget _columnHeader(AppLocalizations l10n, ThemeData theme) {
    final style = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontWeight: FontWeight.w600,
    );
    return Container(
      height: 28,
      padding: const EdgeInsets.only(left: 12, right: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(60),
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withAlpha(120),
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              l10n.remoteColumnName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          SizedBox(
            width: 76,
            child: Text(
              l10n.remoteColumnSize,
              textAlign: TextAlign.right,
              maxLines: 1,
              style: style,
            ),
          ),
          const SizedBox(width: 28),
        ],
      ),
    );
  }

  Widget _quotaFooter(
    AppLocalizations l10n,
    ThemeData theme,
    RemoteStorageQuota quota,
  ) {
    return Container(
      key: const Key('remote-quota'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(40),
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            l10n.remoteQuotaSummary(
              formatQuotaBytes(quota.totalBytes),
              formatQuotaBytes(quota.freeBytes),
              quota.usedPercent.toStringAsFixed(2),
            ),
            maxLines: 1,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  Widget _statusFooter(
    AppLocalizations l10n,
    ThemeData theme, {
    required List<RemoteEntry> entries,
    required int selectedCount,
    required VoidCallback onClearSelection,
  }) {
    final folders = entries.where((entry) => entry.isDirectory).length;
    final files = entries.length - folders;
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(50),
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant.withAlpha(120),
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              l10n.remoteFolderFileSummary(folders, files),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
          ),
          if (selectedCount > 0) ...[
            Text(
              l10n.remoteSelectionCount(selectedCount),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.primary,
                fontSize: 12,
              ),
            ),
            SizedBox(
              width: 24,
              height: 24,
              child: IconButton(
                padding: EdgeInsets.zero,
                iconSize: 14,
                tooltip: l10n.remoteClearSelection,
                icon: const Icon(Icons.close),
                onPressed: onClearSelection,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PaneDropFrame extends StatelessWidget {
  const _PaneDropFrame({
    required this.osHover,
    required this.busy,
    required this.child,
  });

  final bool osHover;
  final bool busy;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      decoration: BoxDecoration(
        color: osHover
            ? theme.colorScheme.primary.withAlpha(10)
            : Colors.transparent,
        border: Border.all(
          color: osHover
              ? theme.colorScheme.primary.withAlpha(140)
              : Colors.transparent,
        ),
      ),
      child: Opacity(opacity: busy ? 0.82 : 1, child: child),
    );
  }
}

/// 本页每一行：主区域可点选/可应用内拖拽，右侧手柄可拖到资源管理器。
class _PaneEntryRow extends StatefulWidget {
  const _PaneEntryRow({
    super.key,
    required this.l10n,
    required this.entry,
    required this.isRemote,
    required this.selected,
    required this.onTap,
    required this.onMenu,
    required this.onTransfer,
    required this.onRename,
    required this.onDelete,
    required this.dragData,
    this.onDropOnFolder,
    this.dragPayload,
    this.dragPayloadProvider,
  });

  final AppLocalizations l10n;
  final RemoteEntry entry;
  final bool isRemote;
  final bool selected;
  final VoidCallback onTap;
  final ValueChanged<Offset> onMenu;
  final VoidCallback onTransfer;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final _PaneDragData dragData;
  final Future<void> Function(_PaneDragData data)? onDropOnFolder;
  final DragPayload? dragPayload;
  final Future<DragPayload?> Function()? dragPayloadProvider;

  @override
  State<_PaneEntryRow> createState() => _PaneEntryRowState();
}

class _PaneEntryRowState extends State<_PaneEntryRow> {
  bool _hovered = false;

  String _sizeLabel() {
    final entry = widget.entry;
    if (entry.isDirectory) return '';
    return formatBytes(entry.size);
  }

  IconData _icon() {
    final entry = widget.entry;
    if (entry.isDirectory) return Icons.folder_outlined;
    final dot = entry.name.lastIndexOf('.');
    final extension = dot < 0
        ? ''
        : entry.name.substring(dot + 1).toLowerCase();
    return switch (extension) {
      'jpg' ||
      'jpeg' ||
      'png' ||
      'gif' ||
      'webp' ||
      'heic' ||
      'bmp' => Icons.image_outlined,
      'mp4' || 'mov' || 'mkv' || 'avi' || 'webm' => Icons.movie_outlined,
      'mp3' ||
      'flac' ||
      'wav' ||
      'aac' ||
      'm4a' ||
      'ogg' => Icons.audiotrack_outlined,
      'pdf' => Icons.picture_as_pdf_outlined,
      'zip' || '7z' || 'rar' || 'gz' || 'tar' => Icons.folder_zip_outlined,
      'doc' || 'docx' || 'txt' || 'md' || 'rtf' => Icons.description_outlined,
      'xls' || 'xlsx' || 'csv' => Icons.table_chart_outlined,
      _ => Icons.insert_drive_file_outlined,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = widget.entry;
    final l10n = widget.l10n;

    Widget buildRow(bool dropActive) {
      final background = dropActive
          ? theme.colorScheme.primary.withAlpha(40)
          : widget.selected
          ? theme.colorScheme.primary.withAlpha(32)
          : _hovered
          ? theme.colorScheme.surfaceContainerHighest.withAlpha(120)
          : Colors.transparent;
      final main = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapDown: (details) => widget.onMenu(details.globalPosition),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Stack(
            alignment: Alignment.centerRight,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 12, right: 4),
                child: Row(
                  children: [
                    Icon(
                      _icon(),
                      size: 19,
                      color: entry.isDirectory
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: 13,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 76,
                      child: Text(
                        _sizeLabel(),
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_hovered || widget.selected)
                Positioned(
                  right: 2,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: Container(
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: theme.colorScheme.outlineVariant.withAlpha(
                            120,
                          ),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _rowAction(
                            widget.isRemote
                                ? Icons.download_outlined
                                : Icons.upload_outlined,
                            widget.isRemote
                                ? l10n.remoteDownload
                                : l10n.remoteUpload,
                            widget.onTransfer,
                          ),
                          _rowAction(
                            Icons.drive_file_rename_outline,
                            l10n.remoteRename,
                            widget.onRename,
                          ),
                          _rowAction(
                            Icons.delete_outline,
                            l10n.remoteDelete,
                            widget.onDelete,
                            destructive: true,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );

      final draggable = Draggable<_PaneDragData>(
        data: widget.dragData,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: _DragFeedback(
          label: widget.dragData.entries.length == 1
              ? entry.name
              : l10n.transferFileCount(widget.dragData.entries.length),
          isDirectory: entry.isDirectory,
        ),
        childWhenDragging: Opacity(opacity: 0.4, child: main),
        child: main,
      );

      final grip = SizedBox(
        width: 28,
        child: Center(
          child: Tooltip(
            message: l10n.remoteDragOutHint,
            waitDuration: const Duration(milliseconds: 500),
            child: DragSource(
              payload: widget.dragPayload,
              payloadProvider: widget.dragPayloadProvider,
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.drag_indicator,
                    size: 16,
                    color: theme.colorScheme.onSurfaceVariant.withAlpha(
                      _hovered ? 220 : 110,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      return MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Container(
          height: 42,
          decoration: BoxDecoration(
            color: background,
            border: dropActive
                ? Border.all(color: theme.colorScheme.primary.withAlpha(160))
                : null,
          ),
          child: Row(
            children: [
              Expanded(child: draggable),
              grip,
            ],
          ),
        ),
      );
    }

    final onDrop = widget.onDropOnFolder;
    if (onDrop == null) return buildRow(false);
    return DragTarget<_PaneDragData>(
      onWillAcceptWithDetails: (details) {
        final entries = details.data.entries;
        if (entries.isEmpty) return false;
        for (final item in entries) {
          if (PathUtils.samePath(item.path, entry.path)) return false;
        }
        return true;
      },
      onAcceptWithDetails: (details) {
        unawaited(onDrop(details.data));
      },
      builder: (context, candidate, rejected) => buildRow(candidate.isNotEmpty),
    );
  }

  Widget _rowAction(
    IconData icon,
    String tooltip,
    VoidCallback onPressed, {
    bool destructive = false,
  }) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 26,
      height: 26,
      child: IconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        iconSize: 16,
        color: destructive ? theme.colorScheme.error : null,
        icon: Icon(icon),
        onPressed: onPressed,
      ),
    );
  }
}

class _DragFeedback extends StatelessWidget {
  const _DragFeedback({required this.label, required this.isDirectory});

  final String label;
  final bool isDirectory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      elevation: 4,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isDirectory
                  ? Icons.folder_outlined
                  : Icons.insert_drive_file_outlined,
              size: 16,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CrumbButton extends StatelessWidget {
  const _CrumbButton({
    required this.label,
    required this.active,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = active
        ? theme.colorScheme.onSurface
        : theme.colorScheme.onSurfaceVariant;
    return Container(
      decoration: BoxDecoration(
        color: active
            ? theme.colorScheme.surfaceContainerHighest.withAlpha(120)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        border: active
            ? Border.all(color: theme.colorScheme.outlineVariant)
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: icon == null ? 8 : 6,
              vertical: 4,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null)
                  Icon(icon, size: 18, color: color)
                else
                  Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 13,
                      color: color,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.label,
    required this.confirmLabel,
    required this.validator,
    this.initial = '',
  });

  final String title;
  final String label;
  final String confirmLabel;
  final String initial;
  final String? Function(String name) validator;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    final error = widget.validator(name);
    setState(() => _error = error);
    if (error == null) Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const Key('remote-name-field'),
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(labelText: widget.label, errorText: _error),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppLocalizations.of(context)!.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

class _PaneSyncProgress extends ConsumerWidget {
  const _PaneSyncProgress({required this.taskId, required this.label});

  final String taskId;
  final String label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final info = ref.watch(
      runControllerProvider.select(
        (state) => (
          running: state.running && state.task?.id == taskId,
          cancelling: state.cancelling,
          fraction: state.progress?.fraction,
          doneFiles: state.progress?.doneFiles,
          totalFiles: state.progress?.totalFiles,
        ),
      ),
    );
    final percent = ((info.fraction ?? 0) * 100).round();
    return Container(
      key: const Key('remote-pane-sync-progress'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              info.fraction == null
                  ? label
                  : '$label  $percent%  (${info.doneFiles ?? 0}/${info.totalFiles ?? 0})',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          if (info.cancelling)
            Text(l10n.progressCancelling, style: theme.textTheme.bodySmall)
          else if (info.running)
            TextButton(
              onPressed: () =>
                  ref.read(runControllerProvider.notifier).cancel(),
              child: Text(l10n.cancel),
            ),
        ],
      ),
    );
  }
}
