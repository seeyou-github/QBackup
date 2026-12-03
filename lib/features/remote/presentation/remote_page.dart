import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/format/byte_format.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/widgets/action_menu.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/labeled_action_button.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/remote_entry.dart';
import '../../../domain/rules/path_utils.dart';
import '../../../domain/services/remote_service.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../common/remote_folder_dialog.dart';
import '../application/download_dir_store.dart';
import '../application/remote_browser.dart';

class RemotePage extends ConsumerWidget {
  const RemotePage({super.key});

  /// 桌面端本页自带顶栏（外壳对 /remote 不再渲染标题栏），空态/错误态也得
  /// 有标题，否则整页看起来「没有归属」。
  Widget _withTitle(BuildContext context, AppLocalizations l10n, Widget body) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        children: [
          if (isDesktopInteraction)
            _remoteBar(
              context,
              children: [
                Text(
                  l10n.navRemote,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
          Expanded(child: body),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final remotesAsync = ref.watch(remotesProvider);

    return remotesAsync.when(
      loading: () => _withTitle(
        context,
        l10n,
        const Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => _withTitle(
        context,
        l10n,
        EmptyState(
          icon: Icons.error_outline,
          title: l10n.loadFailed,
          body: switch (error) {
            AppError(:final summary) => summary,
            _ => error.toString(),
          },
          actionLabel: l10n.retry,
          onAction: () => ref.invalidate(remotesProvider),
        ),
      ),
      data: (all) {
        final remotes = [
          for (final remote in all)
            if (remote.kind == RemoteKind.webdav) remote,
        ];
        if (remotes.isEmpty) {
          return _withTitle(
            context,
            l10n,
            EmptyState(
              icon: Icons.cloud_outlined,
              title: l10n.remoteEmptyTitle,
              body: l10n.remoteEmptyBody,
              actionLabel: l10n.addRemote,
              onAction: () => context.push('/remote/edit'),
            ),
          );
        }
        return _BrowserView(remotes: remotes);
      },
    );
  }
}

/// 远端页顶栏外框：56 高 + 底部分隔线，与外壳其它页面的标题栏同高。
Widget _remoteBar(BuildContext context, {required List<Widget> children}) {
  final theme = Theme.of(context);
  return Container(
    key: const Key('remote-top-bar'),
    height: 56,
    padding: const EdgeInsets.only(left: 16, right: 12),
    decoration: BoxDecoration(
      border: Border(
        bottom: BorderSide(color: theme.colorScheme.outlineVariant, width: 1),
      ),
    ),
    child: Row(children: children),
  );
}

class _BrowserView extends ConsumerStatefulWidget {
  const _BrowserView({required this.remotes});

  final List<RemoteConfig> remotes;

  @override
  ConsumerState<_BrowserView> createState() => _BrowserViewState();
}

class _BrowserViewState extends ConsumerState<_BrowserView> {
  /// 有远端写操作在进行：按钮置灰，避免同一个目录被并发改两次。
  bool _busy = false;

  RemoteConfig _current(RemoteBrowserState browser) {
    for (final remote in widget.remotes) {
      if (remote.id == browser.remoteId) return remote;
    }
    return widget.remotes.first;
  }

  void _refresh(RemoteLocation location) {
    AppLogger.instance.debug('ui', 'remote.refresh', {'path': location.path});
    ref.read(remoteListingCacheProvider).invalidate(location);
    ref.invalidate(remoteListingProvider(location));
  }

  /// 写操作统一入口：串行化、统一错误提示、结束后刷新当前目录。
  Future<void> _mutate(
    String action,
    Future<void> Function() body, {
    String? success,
    RemoteLocation? refresh,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await body();
      if (!mounted) return;
      if (success != null) {
        messenger?.showSnackBar(SnackBar(content: Text(success)));
      }
      final location = refresh ?? _location(ref.read(remoteBrowserProvider));
      ref.read(remoteListingCacheProvider).invalidate(location);
      ref.invalidate(remoteListingProvider(location));
    } on AppError catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'remote.$action.failed',
        error,
        stack,
        {'code': error.code ?? ''},
      );
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.remoteActionFailed(error.code ?? ''))),
      );
    } on Object catch (error, stack) {
      AppLogger.instance.exception('ui', 'remote.$action.failed', error, stack);
      messenger?.showSnackBar(
        SnackBar(content: Text(l10n.remoteActionFailed('$error'))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  RemoteLocation _location(RemoteBrowserState browser) =>
      (remoteId: _current(browser).id, path: browser.path);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final browser = ref.watch(remoteBrowserProvider);
    final current = _current(browser);
    final location = (remoteId: current.id, path: browser.path);
    final listingAsync = ref.watch(remoteListingProvider(location));
    final entries = listingAsync.asData?.value ?? const <RemoteEntry>[];
    final sorted = [...entries]
      ..sort((a, b) {
        if (a.isDirectory != b.isDirectory) {
          return a.isDirectory ? -1 : 1;
        }
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(browser, current, location, entries),
          _addressBar(l10n, browser, current, entries),
          const Divider(height: 1),
          Expanded(
            child: listingAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => EmptyState(
                icon: Icons.error_outline,
                title: l10n.loadFailed,
                body: switch (error) {
                  AppError(:final summary) => summary,
                  _ => error.toString(),
                },
                actionLabel: l10n.retry,
                onAction: () => _refresh(location),
              ),
              data: (_) => sorted.isEmpty
                  ? Center(
                      child: Text(
                        l10n.remoteDirEmpty,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.separated(
                      itemCount: sorted.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 1,
                        thickness: 1,
                        color: Theme.of(context).colorScheme.outlineVariant
                            .withAlpha(90),
                      ),
                      itemBuilder: (context, index) => _EntryRow(
                        entry: sorted[index],
                        selecting: browser.selecting,
                        selected: browser.selection.contains(
                          sorted[index].path,
                        ),
                        onTap: () => _onTap(browser, sorted[index]),
                        onToggle: () => ref
                            .read(remoteBrowserProvider.notifier)
                            .toggle(sorted[index].path),
                        onDownload: () => _download(current, sorted[index]),
                        onRename: () => _rename(current, sorted[index]),
                        onDelete: () => _delete(current, [sorted[index].path]),
                        menu: _menuFor(l10n, browser, current),
                        onMenuSelected: (value) =>
                            _onMenu(value, browser, current, [sorted[index]]),
                      ),
                    ),
            ),
          ),
          if (browser.selecting) _selectionBar(l10n, browser, current, sorted),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- 顶栏

  Widget _header(
    RemoteBrowserState browser,
    RemoteConfig current,
    RemoteLocation location,
    List<RemoteEntry> entries,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final desktop = isDesktopInteraction;
    // 图标+文字三个按钮 + 设备下拉大约要 460 逻辑像素，窄屏放不下就退回纯图标。
    final roomy = MediaQuery.sizeOf(context).width >= 520;
    return _remoteBar(
      context,
      children: [
        // 桌面端由本页自己画顶栏（外壳对 /remote 不再渲染标题栏），
        // 标题与设备下拉、三个操作按钮同处一行，与设计稿一致。
        if (desktop) ...[
          Text(l10n.navRemote, style: theme.textTheme.titleMedium),
          const SizedBox(width: 16),
        ],
        Expanded(
          child: Container(
            height: 32,
            padding: const EdgeInsets.only(left: 10, right: 4),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withAlpha(150),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: current.id,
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
                  for (final remote in widget.remotes)
                    DropdownMenuItem(
                      value: remote.id,
                      child: Text(
                        remote.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) {
                  if (id != null) {
                    ref.read(remoteBrowserProvider.notifier).selectRemote(id);
                  }
                },
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        LabeledActionButton(
          key: const Key('remote-new-folder'),
          icon: Icons.create_new_folder_outlined,
          label: l10n.newFolder,
          primary: true,
          iconOnly: !roomy,
          onPressed: _busy
              ? null
              : () => _createFolder(current, location, entries),
        ),
        const SizedBox(width: 6),
        // Windows 的系统对话框没法同时选文件和文件夹，所以「上传」先给
        // 两个入口，选完再各自弹对应的系统选择框。
        Builder(
          builder: (buttonContext) => LabeledActionButton(
            key: const Key('remote-upload'),
            icon: Icons.upload_file_outlined,
            label: l10n.remoteUpload,
            iconOnly: !roomy,
            onPressed: _busy ? null : () => _upload(current, buttonContext),
          ),
        ),
        const SizedBox(width: 6),
        LabeledActionButton(
          key: const Key('remote-refresh'),
          icon: Icons.refresh,
          label: l10n.refresh,
          iconOnly: !roomy,
          onPressed: () => _refresh(location),
        ),
      ],
    );
  }

  // -------------------------------------------------------------- 地址栏

  Widget _addressBar(
    AppLocalizations l10n,
    RemoteBrowserState browser,
    RemoteConfig current,
    List<RemoteEntry> entries,
  ) {
    final theme = Theme.of(context);
    final controller = ref.read(remoteBrowserProvider.notifier);
    final segments = PathUtils.segments(browser.path);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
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
                    onTap: () => controller.enter(''),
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
                          controller.enter(segments.take(index + 1).join('/')),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------- 多选栏

  Widget _selectionBar(
    AppLocalizations l10n,
    RemoteBrowserState browser,
    RemoteConfig current,
    List<RemoteEntry> entries,
  ) {
    final theme = Theme.of(context);
    final controller = ref.read(remoteBrowserProvider.notifier);
    final paths = [for (final entry in entries) entry.path];
    final selected = browser.selection.toList();
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              l10n.remoteSelectionCount(browser.selection.length),
              style: theme.textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _barAction(
                    l10n.remoteSelectAll,
                    () => controller.selectAll(paths),
                  ),
                  _barAction(
                    l10n.remoteInvertSelection,
                    () => controller.invertSelection(paths),
                  ),
                  _barAction(
                    l10n.remoteClearSelection,
                    controller.clearSelection,
                  ),
                  _barAction(
                    l10n.remoteCopyTo,
                    selected.isEmpty
                        ? null
                        : () => _copyOrMoveTo(current, selected, move: false),
                  ),
                  _barAction(
                    l10n.remoteMoveTo,
                    selected.isEmpty
                        ? null
                        : () => _copyOrMoveTo(current, selected, move: true),
                  ),
                  _barAction(
                    l10n.remoteDeleteSelected,
                    selected.isEmpty ? null : () => _delete(current, selected),
                    destructive: true,
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: l10n.cancel,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => controller.setSelecting(false),
          ),
        ],
      ),
    );
  }

  Widget _barAction(
    String label,
    VoidCallback? onPressed, {
    bool destructive = false,
  }) {
    final theme = Theme.of(context);
    return TextButton(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(fontSize: 12),
        foregroundColor: destructive ? theme.colorScheme.error : null,
      ),
      onPressed: onPressed,
      child: Text(label),
    );
  }

  // -------------------------------------------------------------- 菜单

  List<MenuAction<String>> _menuFor(
    AppLocalizations l10n,
    RemoteBrowserState browser,
    RemoteConfig current,
  ) {
    final canPaste =
        browser.clipboard != null && browser.clipboard!.remoteId == current.id;
    if (isDesktopInteraction) {
      return [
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
          value: 'select',
          label: l10n.remoteMultiSelect,
          icon: Icons.checklist,
        ),
        MenuAction(
          value: 'copy',
          label: l10n.remoteCopy,
          icon: Icons.content_copy_outlined,
        ),
        MenuAction(
          value: 'cut',
          label: l10n.remoteCut,
          icon: Icons.content_cut,
        ),
        MenuAction(
          value: 'paste',
          label: l10n.remotePaste,
          icon: Icons.content_paste_outlined,
          enabled: canPaste,
        ),
        MenuAction(
          value: 'delete',
          label: l10n.remoteDelete,
          icon: Icons.delete_outline,
          destructive: true,
        ),
      ];
    }
    return [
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
        value: 'select',
        label: l10n.remoteMultiSelect,
        icon: Icons.checklist,
      ),
      MenuAction(
        value: 'copyTo',
        label: l10n.remoteCopyTo,
        icon: Icons.content_copy_outlined,
      ),
      MenuAction(
        value: 'moveTo',
        label: l10n.remoteMoveTo,
        icon: Icons.drive_file_move_outlined,
      ),
      MenuAction(
        value: 'delete',
        label: l10n.remoteDelete,
        icon: Icons.delete_outline,
        destructive: true,
      ),
    ];
  }

  Future<void> _onMenu(
    String value,
    RemoteBrowserState browser,
    RemoteConfig current,
    List<RemoteEntry> entries,
  ) async {
    final entry = entries.first;
    final controller = ref.read(remoteBrowserProvider.notifier);
    switch (value) {
      case 'download':
        await _download(current, entry);
      case 'rename':
        await _rename(current, entry);
      case 'select':
        controller.setSelecting(true);
        controller.toggle(entry.path);
      case 'copy':
        controller.copy([entry.path], cut: false, remoteId: current.id);
      case 'cut':
        controller.copy([entry.path], cut: true, remoteId: current.id);
      case 'paste':
        await _paste(current);
      case 'copyTo':
        await _copyOrMoveTo(current, [entry.path], move: false);
      case 'moveTo':
        await _copyOrMoveTo(current, [entry.path], move: true);
      case 'delete':
        await _delete(current, [entry.path]);
    }
  }

  void _onTap(RemoteBrowserState browser, RemoteEntry entry) {
    if (browser.selecting) {
      ref.read(remoteBrowserProvider.notifier).toggle(entry.path);
      return;
    }
    if (entry.isDirectory) {
      ref.read(remoteBrowserProvider.notifier).enter(entry.path);
      return;
    }
    final l10n = AppLocalizations.of(context)!;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(l10n.comingSoon)));
  }

  // -------------------------------------------------------------- 操作

  Future<void> _rename(RemoteConfig remote, RemoteEntry entry) async {
    final l10n = AppLocalizations.of(context)!;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(l10n: l10n, initial: entry.name),
    );
    if (name == null || name == entry.name) return;
    final parent = PathUtils.segments(entry.path);
    final target = PathUtils.join(
      parent.length <= 1 ? '' : parent.sublist(0, parent.length - 1).join('/'),
      name,
    );
    await _mutate('rename', () async {
      final service = ref.read(remoteServiceProvider);
      final mover = service is RemoteFileMover
          ? service as RemoteFileMover
          : null;
      if (mover == null) {
        throw AppError(
          AppErrorCategory.config,
          code: 'remote.unsupported',
          message: l10n.remoteActionUnsupported,
        );
      }
      await mover.move(remote, entry.path, target);
    }, success: l10n.remoteRenamed(name));
  }

  Future<void> _delete(RemoteConfig remote, List<String> paths) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.remoteDeleteSelectedTitle),
        content: Text(l10n.remoteDeleteSelectedBody(paths.length)),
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
    if (confirmed != true) return;
    await _mutate('delete', () async {
      final service = ref.read(remoteServiceProvider);
      final remover = service is RemoteFileRemover
          ? service as RemoteFileRemover
          : null;
      if (remover == null) {
        throw AppError(
          AppErrorCategory.config,
          code: 'remote.unsupported',
          message: l10n.remoteActionUnsupported,
        );
      }
      for (final path in paths) {
        await remover.delete(remote, path);
      }
    }, success: l10n.remoteDeleted(paths.length));
    if (!mounted) return;
    ref.read(remoteBrowserProvider.notifier).clearSelection();
  }

  Future<void> _paste(RemoteConfig remote) async {
    final l10n = AppLocalizations.of(context)!;
    final browser = ref.read(remoteBrowserProvider);
    final clipboard = browser.clipboard;
    if (clipboard == null || clipboard.remoteId != remote.id) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(l10n.remoteClipboardEmpty)));
      return;
    }
    final target = browser.path;
    await _transfer(
      remote,
      clipboard.paths,
      target,
      move: clipboard.cut,
      success: clipboard.cut
          ? l10n.remoteMoved(clipboard.paths.length)
          : l10n.remoteCopied(clipboard.paths.length),
      sourceDir: clipboard.sourceDir,
    );
    if (clipboard.cut && mounted) {
      ref.read(remoteBrowserProvider.notifier).clearClipboard();
    }
  }

  Future<void> _copyOrMoveTo(
    RemoteConfig remote,
    List<String> paths, {
    required bool move,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final target = await RemoteFolderDialog.show(
      context,
      remote: remote,
      initialPath: ref.read(remoteBrowserProvider).path,
    );
    if (target == null || !mounted) return;
    await _transfer(
      remote,
      paths,
      target,
      move: move,
      success: move
          ? l10n.remoteMoved(paths.length)
          : l10n.remoteCopied(paths.length),
    );
    if (!mounted) return;
    ref.read(remoteBrowserProvider.notifier).clearSelection();
  }

  /// 把若干条目复制/移动到 [targetDir]。同名覆盖由服务端 `Overwrite: T` 保证。
  Future<void> _transfer(
    RemoteConfig remote,
    List<String> paths,
    String targetDir, {
    required bool move,
    required String success,
    String? sourceDir,
  }) async {
    await _mutate('transfer', () async {
      final service = ref.read(remoteServiceProvider);
      final copier = service is RemoteFileCopier
          ? service as RemoteFileCopier
          : null;
      final mover = service is RemoteFileMover
          ? service as RemoteFileMover
          : null;
      for (final path in paths) {
        final name = PathUtils.segments(path).last;
        final target = PathUtils.join(targetDir, name);
        if (target == path) continue;
        if (move) {
          if (mover == null) {
            throw AppError(
              AppErrorCategory.config,
              code: 'remote.unsupported',
              message: 'move unsupported',
            );
          }
          await mover.move(remote, path, target);
        } else {
          if (copier == null) {
            throw AppError(
              AppErrorCategory.config,
              code: 'remote.unsupported',
              message: 'copy unsupported',
            );
          }
          await copier.copy(remote, path, target);
        }
      }
    }, success: success);
    if (sourceDir != null) {
      ref.read(remoteListingCacheProvider).invalidate((
        remoteId: remote.id,
        path: sourceDir,
      ));
    }
  }

  /// 下载到用户**自己选**的目录：不再默默写进系统下载目录。
  ///
  /// 选择框默认定位到上次选过的目录（记在 Settings 里），没选过才退回系统下载目录。
  Future<void> _download(RemoteConfig remote, RemoteEntry entry) async {
    final l10n = AppLocalizations.of(context)!;
    final store = ref.read(downloadDirStoreProvider);
    final initial = await store.last() ?? await _defaultDownloadDir();
    if (!mounted) return;
    final picked = await getDirectoryPath(
      initialDirectory: initial,
      confirmButtonText: l10n.remoteDownloadPickDir,
    );
    if (picked == null || !mounted) return;
    await store.remember(picked);
    if (!mounted) return;
    await _mutate('download', () async {
      await Directory(picked).create(recursive: true);
      await _downloadEntry(remote, entry, picked);
    }, success: l10n.remoteDownloaded(p.join(picked, entry.name)));
  }

  Future<String?> _defaultDownloadDir() async {
    try {
      final dir = await getDownloadsDirectory();
      if (dir != null) return dir.path;
    } on Object {
      // 部分平台没有「下载」目录，退回应用文档目录；再不行就不给初始值。
    }
    try {
      return (await getApplicationDocumentsDirectory()).path;
    } on Object {
      return null;
    }
  }

  /// 上传：系统文件选择框（可多选）或整目录上传，保留目录结构。
  Future<void> _upload(RemoteConfig remote, BuildContext anchor) async {
    final l10n = AppLocalizations.of(context)!;
    final box = anchor.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    final position = box == null || overlay == null
        ? null
        : box.localToGlobal(box.size.bottomLeft(Offset.zero));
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
      globalPosition: position,
    );
    if (choice == null || !mounted) return;

    final targetDir = ref.read(remoteBrowserProvider).path;
    final uploads = <({String local, String remote})>[];

    if (choice == 'files') {
      final picked = await openFiles();
      if (picked.isEmpty) {
        _toast(l10n.remoteUploadEmpty);
        return;
      }
      for (final file in picked) {
        uploads.add((
          local: file.path,
          remote: PathUtils.join(targetDir, p.basename(file.path)),
        ));
      }
    } else {
      final dir = await getDirectoryPath();
      if (dir == null) return;
      final base = p.basename(dir);
      await for (final entity in Directory(
        dir,
      ).list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final rel = p.relative(entity.path, from: dir).replaceAll(r'\', '/');
        uploads.add((
          local: entity.path,
          remote: PathUtils.join(targetDir, '$base/$rel'),
        ));
      }
      if (uploads.isEmpty) {
        _toast(l10n.remoteUploadEmpty);
        return;
      }
    }

    await _mutate('upload', () async {
      final service = ref.read(remoteServiceProvider);
      for (final item in uploads) {
        final handle = await service.upload(remote, item.local, item.remote);
        await handle.done;
      }
    }, success: l10n.remoteUploaded(uploads.length));
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _downloadEntry(
    RemoteConfig remote,
    RemoteEntry entry,
    String targetDir,
  ) async {
    final service = ref.read(remoteServiceProvider);
    if (entry.isDirectory) {
      final dir = Directory(p.join(targetDir, entry.name));
      await dir.create(recursive: true);
      final children = await service.list(remote, entry.path);
      for (final child in children) {
        await _downloadEntry(remote, child, dir.path);
      }
      return;
    }
    final handle = await service.download(
      remote,
      entry.path,
      p.join(targetDir, entry.name),
    );
    await handle.done;
  }

  Future<void> _createFolder(
    RemoteConfig remote,
    RemoteLocation location,
    List<RemoteEntry> entries,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final existing = {for (final entry in entries) entry.name.toLowerCase()};
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NewFolderDialog(l10n: l10n, existing: existing),
    );
    if (name == null) return;
    await _mutate(
      'mkdir',
      () => ref
          .read(remoteServiceProvider)
          .mkdir(remote, PathUtils.join(location.path, name)),
      success: l10n.folderCreated,
    );
  }
}

// ------------------------------------------------------------------ 组件

/// 地址栏的一段：根目录用主页图标，其余显示文件夹名；当前层高亮。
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

/// 文件/目录行：桌面端悬浮显示操作按钮，右键/长按弹出完整菜单。
///
/// 菜单弹出期间本行保持高亮（[menuOpen]），菜单收起即恢复——否则鼠标一移开，
/// 用户就看不出这个菜单是在操作哪一项。菜单位置也由本行决定：桌面端贴鼠标
/// 右侧，移动端贴本行下沿。
class _EntryRow extends StatefulWidget {
  const _EntryRow({
    required this.entry,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onToggle,
    required this.onDownload,
    required this.onRename,
    required this.onDelete,
    required this.menu,
    required this.onMenuSelected,
  });

  final RemoteEntry entry;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onToggle;
  final VoidCallback onDownload;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final List<MenuAction<String>> menu;
  final ValueChanged<String> onMenuSelected;

  @override
  State<_EntryRow> createState() => _EntryRowState();
}

class _EntryRowState extends State<_EntryRow> {
  bool _hovered = false;
  bool _menuOpen = false;

  /// [cursor] 为空表示长按（移动端）：菜单贴在本行下方；否则贴鼠标右侧。
  Future<void> _openMenu({Offset? cursor}) async {
    if (_menuOpen) return;
    final box = context.findRenderObject() as RenderBox?;
    final Offset anchor;
    if (cursor != null) {
      anchor = cursor + const Offset(6, -4);
    } else if (box != null && box.hasSize) {
      anchor = box.localToGlobal(Offset(0, box.size.height));
    } else {
      anchor = Offset.zero;
    }
    setState(() => _menuOpen = true);
    final value = await showActionPopup<String>(
      context,
      actions: widget.menu,
      anchor: anchor,
    );
    if (!mounted) return;
    setState(() => _menuOpen = false);
    if (value != null) widget.onMenuSelected(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = widget.entry;
    final background = widget.selected || _menuOpen
        ? theme.colorScheme.primary.withAlpha(28)
        : _hovered
        ? theme.colorScheme.surfaceContainerHighest.withAlpha(120)
        : Colors.transparent;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onSecondaryTapDown: (details) =>
          _openMenu(cursor: details.globalPosition),
      onLongPressStart: (_) => _openMenu(),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          color: background,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Row(
            children: [
              if (widget.selecting) ...[
                Checkbox(
                  value: widget.selected,
                  onChanged: (_) => widget.onToggle(),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                const SizedBox(width: 6),
              ],
              Icon(
                _iconFor(entry),
                size: 20,
                color: entry.isDirectory
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      _subtitle(entry),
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
              // 悬浮（或菜单打开）时露出三个行内操作，其余时候右侧留白。
              if ((_hovered || _menuOpen) && !widget.selecting)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _rowAction(
                      Icons.download_outlined,
                      AppLocalizations.of(context)!.remoteDownload,
                      widget.onDownload,
                    ),
                    _rowAction(
                      Icons.drive_file_rename_outline,
                      AppLocalizations.of(context)!.remoteRename,
                      widget.onRename,
                    ),
                    _rowAction(
                      Icons.delete_outline,
                      AppLocalizations.of(context)!.remoteDelete,
                      widget.onDelete,
                      destructive: true,
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rowAction(
    IconData icon,
    String tooltip,
    VoidCallback onPressed, {
    bool destructive = false,
  }) {
    final theme = Theme.of(context);
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.all(4),
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
      iconSize: 18,
      color: destructive ? theme.colorScheme.error : null,
      icon: Icon(icon),
      onPressed: onPressed,
    );
  }

  String _subtitle(RemoteEntry entry) {
    final modified = entry.modified == null
        ? ''
        : DateFormat('yyyy-MM-dd HH:mm').format(entry.modified!.toLocal());
    if (entry.isDirectory) return modified;
    if (modified.isEmpty) return formatBytes(entry.size);
    return '${formatBytes(entry.size)} · $modified';
  }
}

IconData _iconFor(RemoteEntry entry) {
  if (entry.isDirectory) return Icons.folder_outlined;
  final dot = entry.name.lastIndexOf('.');
  final extension = dot < 0 ? '' : entry.name.substring(dot + 1).toLowerCase();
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

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.l10n, required this.initial});

  final AppLocalizations l10n;
  final String initial;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _controller = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    final l10n = widget.l10n;
    if (name.isEmpty) {
      setState(() => _error = l10n.remoteRenameRequired);
      return;
    }
    if (name.contains('/') ||
        name.contains('\\') ||
        PathUtils.validateRelative(name) != null) {
      setState(() => _error = l10n.remoteNameInvalid);
      return;
    }
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    return AlertDialog(
      title: Text(l10n.remoteRenameTitle),
      content: TextField(
        key: const Key('remote-rename-field'),
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: l10n.remoteRenameLabel,
          errorText: _error,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(l10n.remoteRenameAction)),
      ],
    );
  }
}

class _NewFolderDialog extends StatefulWidget {
  const _NewFolderDialog({required this.l10n, required this.existing});

  final AppLocalizations l10n;
  final Set<String> existing;

  @override
  State<_NewFolderDialog> createState() => _NewFolderDialogState();
}

class _NewFolderDialogState extends State<_NewFolderDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _validate(String name) {
    final l10n = widget.l10n;
    final trimmed = name.trim();
    if (trimmed.isEmpty) return l10n.folderNameRequired;
    if (trimmed.contains('/') ||
        trimmed.contains('\\') ||
        PathUtils.validateRelative(trimmed) != null) {
      return l10n.folderNameInvalid;
    }
    if (widget.existing.contains(trimmed.toLowerCase())) {
      return l10n.folderExists;
    }
    return null;
  }

  void _submit() {
    final name = _controller.text.trim();
    final error = _validate(name);
    setState(() => _error = error);
    if (error == null) {
      Navigator.of(context).pop(name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    return AlertDialog(
      title: Text(l10n.newFolder),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: l10n.folderNameLabel,
          errorText: _error,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(l10n.folderCreateAction)),
      ],
    );
  }
}
