import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:ffi/ffi.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:win_drag_source/win_drag_source.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/format/byte_format.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/widgets/action_menu.dart';
import '../../../core/widgets/app_alert.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/labeled_action_button.dart';
import '../../../data/services/target_resolver.dart';
import '../../../domain/models/lan_device.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/remote_entry.dart';
import '../../../domain/models/remote_storage_quota.dart';
import '../../../domain/rules/path_utils.dart';
import '../../../domain/services/remote_service.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../platform/windows_pointer_probe.dart';
import '../../common/path_picker.dart';
import '../../common/remote_folder_dialog.dart';
import '../../profile/webdav/presentation/webdav_editor_page.dart';
import '../../progress/application/transfer_tasks_controller.dart';
import '../application/download_dir_store.dart';
import '../application/drag_out_stager.dart';
import '../application/remote_browser.dart';
import '../application/remote_quota.dart';
import 'remote_delete_progress.dart';
import 'remote_properties_dialog.dart';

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

    // 移动端远端页没有外壳 AppBar（页面自绘顶栏），需要自己避开状态栏；
    // 桌面端 MediaQuery 顶部 padding 为 0，不影响布局。
    return SafeArea(
      top: true,
      bottom: false,
      child: remotesAsync.when(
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
              if (remote.kind == RemoteKind.webdav ||
                  (remote.kind == RemoteKind.lan &&
                      isUsableTargetConfig(remote)))
                remote,
          ];
          final liveDevices =
              ref.watch(lanDevicesProvider).asData?.value ??
              const <LanDevice>[];
          final choices = _buildRemoteChoices(remotes, liveDevices);
          if (choices.isEmpty) {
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
          return _BrowserView(choices: choices);
        },
      ),
    );
  }
}

/// 远端页下拉里的一项：已保存的 WebDAV/局域网设备，或刚发现但还没添加的
/// 在线局域网设备（选中它时先进入添加设备页面配置接收码）。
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

/// 一次行拖拽的会话：应用内拖到文件夹移动，拖出窗口后交给系统 OLE 导出。
class _DragSession {
  _DragSession({
    required this.remote,
    required this.entries,
    required this.primary,
    required this.position,
    required this.pointer,
    required this.devicePixelRatio,
  });

  final RemoteConfig remote;
  final List<RemoteEntry> entries;

  /// 指针按下的那一行：系统拖出一次只导出它（`CF_HDROP` 单路径）。
  final RemoteEntry primary;
  final int? pointer;
  final double devicePixelRatio;

  Offset position;
  bool leftWindow = false;
  bool stagingStarted = false;
  bool stagingDone = false;
  bool stagingFailed = false;
  String? stagedPath;
  bool osDragStarted = false;
  bool finished = false;

  /// 指针已拖出窗口但还没等暂存完成就松手了：暂存完成后提示用户再拖一次。
  bool abortedOutside = false;
}

/// 给 OLE 拖拽虚影窗口用的 BGRA 像素缓冲。
class _GhostBitmap {
  _GhostBitmap(this.width, this.height, this.pixels);

  final int width;
  final int height;
  final Pointer<Uint32> pixels;

  void dispose() => calloc.free(pixels);
}

List<_RemoteChoice> _buildRemoteChoices(
  List<RemoteConfig> savedRemotes,
  List<LanDevice> liveDevices,
) {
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
  const _BrowserView({required this.choices});

  final List<_RemoteChoice> choices;

  @override
  ConsumerState<_BrowserView> createState() => _BrowserViewState();
}

class _BrowserViewState extends ConsumerState<_BrowserView> {
  /// 有远端写操作在进行：按钮置灰，避免同一个目录被并发改两次。
  bool _busy = false;

  /// 正在执行「刷新」：列表与容量都重新拉完（成功或失败）后复位，按钮据此播放/停止转圈。
  bool _refreshing = false;

  final DragOutStager _dragOutStager = DragOutStager();
  final Map<String, GlobalKey> _folderKeys = {};
  final ValueNotifier<Offset> _dragGhostPosition = ValueNotifier(Offset.zero);
  final GlobalKey _dragGhostKey = GlobalKey();
  OverlayEntry? _dragGhostEntry;
  Timer? _dragPollTimer;
  _DragSession? _dragSession;
  String? _dropFolderPath;
  bool _osHover = false;
  String? _stagingName;

  @override
  void dispose() {
    _dragPollTimer?.cancel();
    _dragGhostEntry?.remove();
    _dragGhostEntry = null;
    _dragGhostPosition.dispose();
    super.dispose();
  }

  _RemoteChoice? _currentChoice(RemoteBrowserState browser) {
    for (final choice in widget.choices) {
      if (choice.saved != null && choice.saved!.id == browser.remoteId) {
        return choice;
      }
    }
    for (final choice in widget.choices) {
      if (choice.saved != null) return choice;
    }
    return null;
  }

  RemoteConfig? _current(RemoteBrowserState browser) =>
      _currentChoice(browser)?.saved;

  /// 下拉选择：已添加设备直接切换；未添加的在线局域网设备先打开添加设备页
  /// （默认选中该设备并要求输入接收码），保存后再切到新保存的设备。
  Future<void> _selectChoice(String id) async {
    _RemoteChoice? choice;
    for (final item in widget.choices) {
      if (item.id == id) {
        choice = item;
        break;
      }
    }
    if (choice == null) return;
    if (!choice.isUnaddedLan) {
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
      ref.read(remoteBrowserProvider.notifier).selectRemote(saved.id);
    }
  }

  Future<void> _refresh(RemoteLocation location) async {
    // 转圈期间忽略重复点击：已经在拉的同一份列表与容量没必要再发一遍。
    if (_refreshing) return;
    AppLogger.instance.debug('ui', 'remote.refresh', {'path': location.path});
    ref.read(remoteListingCacheProvider).invalidate(location);
    setState(() => _refreshing = true);
    // 两个 provider 的失败态分别由页面错误区与容量条隐藏逻辑展示；这里把
    // 错误吞掉只是为了「刷新动作」能等到两边都出结果，转圈不会永远转下去。
    Future<void> settle(Future<Object?> future) => future.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {
        AppLogger.instance.debug('ui', 'remote.refresh.failed', {
          'path': location.path,
          'error': '$error',
        });
      },
    );
    try {
      await Future.wait([
        settle(ref.refresh(remoteListingProvider(location).future)),
        // 点刷新时重新获取容量信息：刚传完大文件，剩余空间应该跟着变。
        settle(ref.refresh(remoteQuotaProvider(location.remoteId).future)),
      ]);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  /// 写操作统一入口：置忙 → 执行 → 刷新列表；失败弹提示并记日志。
  ///
  /// 返回是否真的成功了——多选栏要靠它决定「操作完就把工具栏收起来」，
  /// 失败或被占用时停在原样，别把用户的选择也一起清掉。
  Future<bool> _mutate(
    String action,
    Future<void> Function() body, {
    RemoteLocation? refresh,
  }) async {
    if (_busy) return false;
    setState(() => _busy = true);
    final l10n = AppLocalizations.of(context)!;
    try {
      await body();
      // 成功静默：列表/目录树已经反映结果，失败才需要显式告知。
      if (!mounted) return true;
      final location = refresh ?? _location(ref.read(remoteBrowserProvider));
      ref.read(remoteListingCacheProvider).invalidate(location);
      ref.invalidate(remoteListingProvider(location));
      // 新建/复制/移动/改名都可能改变已用容量，顺便重取一次。
      ref.invalidate(remoteQuotaProvider(location.remoteId));
      return true;
    } on AppError catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'remote.$action.failed',
        error,
        stack,
        {'code': error.code ?? ''},
      );
      if (mounted) {
        showAppAlert(context, l10n.remoteActionFailed(error.code ?? ''));
      }
      return false;
    } on Object catch (error, stack) {
      AppLogger.instance.exception('ui', 'remote.$action.failed', error, stack);
      if (mounted) showAppAlert(context, l10n.remoteActionFailed('$error'));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  RemoteLocation _location(RemoteBrowserState browser) =>
      (remoteId: _current(browser)!.id, path: browser.path);

  /// 返回上一层目录；已在根目录时返回 false。
  bool _goParent() {
    final segments = PathUtils.segments(ref.read(remoteBrowserProvider).path);
    if (segments.isEmpty) return false;
    ref
        .read(remoteBrowserProvider.notifier)
        .enter(segments.sublist(0, segments.length - 1).join('/'));
    return true;
  }

  /// 鼠标侧键「后退」：远端页回到上一层目录，而不是退回上一页。
  void _onMouseBack(PointerDownEvent event) {
    if (event.buttons & kBackMouseButton == 0) return;
    _goParent();
  }

  // ---------------------------------------------------------------- 拖拽

  GlobalKey _folderKey(String path) =>
      _folderKeys.putIfAbsent(path, GlobalKey.new);

  /// 系统拖入落点命中文件夹行时返回该目录，否则返回 null（落到当前目录）。
  String? _folderAt(Offset globalPosition) {
    String? found;
    double smallest = double.infinity;
    for (final entry in _folderKeys.entries) {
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

  /// 小文件在行拖拽一开始就预暂存，拖出窗口时通常已就绪；大文件/文件夹
  /// 等到真正拖出窗口再下载，避免应用内移动文件夹时白下整目录。
  static const int _preStageMaxBytes = 4 * 1024 * 1024;

  /// 开始一次行拖拽：显示跟随指针的标签，必要时预暂存。
  void _startRowDrag(
    RemoteConfig? remote,
    List<RemoteEntry> entries,
    RemoteEntry primary,
    Offset globalPosition,
    int? pointer,
  ) {
    if (remote == null || entries.isEmpty || _dragSession != null) return;
    final session = _DragSession(
      remote: remote,
      entries: entries,
      primary: primary,
      position: globalPosition,
      pointer: pointer,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    _dragSession = session;
    _showDragGhost(session);
    _startDragPolling();
    if (!primary.isDirectory && primary.size <= _preStageMaxBytes) {
      _ensureStaging(session);
    }
  }

  /// 只有拖出应用窗口后才需要落临时副本：应用内拖到文件夹移动不该触发下载。
  void _ensureStaging(_DragSession session) {
    if (session.stagingStarted || session.finished) return;
    session.stagingStarted = true;
    unawaited(_stageForDragSession(session));
  }

  Future<void> _stageForDragSession(_DragSession session) async {
    final l10n = AppLocalizations.of(context)!;
    setState(() => _stagingName = session.primary.name);
    try {
      final path = await _dragOutStager.stageRemoteEntry(
        service: ref.read(remoteServiceProvider),
        remote: session.remote,
        entry: session.primary,
      );
      session.stagedPath = path;
      session.stagingDone = true;
      if (session.finished) {
        if (session.abortedOutside && mounted) {
          showAppAlert(
            context,
            l10n.remoteDragOutReady(session.primary.name),
            kind: AppAlertKind.info,
          );
        }
        return;
      }
      _maybeStartOsDrag(session);
    } on Object catch (error, stack) {
      session.stagingFailed = true;
      AppLogger.instance.exception(
        'ui',
        'remote.dragOut.failed',
        error,
        stack,
        {'remoteId': session.remote.id, 'path': session.primary.path},
      );
      if (session.finished) return;
      _finishDragSession();
      if (mounted) {
        _alert(
          l10n.remoteActionFailed(
            error is AppError ? (error.code ?? error.summary) : '$error',
          ),
        );
      }
    } finally {
      if (mounted &&
          _stagingName == session.primary.name &&
          (_dragSession == null || _dragSession == session)) {
        setState(() => _stagingName = null);
      }
    }
  }

  void _startDragPolling() {
    _dragPollTimer?.cancel();
    if (!Platform.isWindows) return;
    _dragPollTimer = Timer.periodic(
      const Duration(milliseconds: 30),
      (_) => _onDragPoll(),
    );
  }

  void _onDragPoll() {
    final session = _dragSession;
    if (session == null || session.finished || session.osDragStarted) return;
    if (!WindowsPointerProbe.isPrimaryButtonDown()) {
      _finalizeDragRelease(session);
      return;
    }
    if (!mounted) return;
    final cursor = WindowsPointerProbe.cursorPosition();
    final rect = WindowsPointerProbe.clientRectOnScreen();
    if (cursor == null || rect == null) return;
    final global = (cursor - rect.topLeft) / session.devicePixelRatio;
    _updateDragPosition(session, global);
  }

  void _updateDragPosition(_DragSession session, Offset globalPosition) {
    if (session.finished) return;
    session.position = globalPosition;
    _dragGhostPosition.value = globalPosition;
    if (!mounted) return;
    final inside = _isPointerInsideApp(globalPosition);
    final leftWindowChanged = session.leftWindow != !inside;
    session.leftWindow = !inside;
    var folder = inside ? _folderAt(globalPosition) : null;
    final candidate = folder;
    if (candidate != null) {
      for (final entry in session.entries) {
        if (PathUtils.samePath(entry.path, candidate) ||
            PathUtils.isWithin(candidate, entry.path)) {
          folder = null;
          break;
        }
      }
    }
    if (folder != _dropFolderPath || leftWindowChanged) {
      setState(() => _dropFolderPath = folder);
    }
    if (!inside) {
      _ensureStaging(session);
      _maybeStartOsDrag(session);
    }
  }

  bool _isPointerInsideApp(Offset globalPosition) {
    final probe = WindowsPointerProbe.isCursorInsideClient();
    if (probe != null) return probe;
    if (!mounted) return true;
    final size = MediaQuery.sizeOf(context);
    return globalPosition.dx >= 0 &&
        globalPosition.dy >= 0 &&
        globalPosition.dx <= size.width &&
        globalPosition.dy <= size.height;
  }

  void _maybeStartOsDrag(_DragSession session) {
    if (!Platform.isWindows) return;
    if (session.finished || session.osDragStarted || !session.stagingDone) {
      return;
    }
    if (!session.leftWindow) return;
    if (!WindowsPointerProbe.isPrimaryButtonDown()) return;
    session.osDragStarted = true;
    unawaited(_startOsDrag(session));
  }

  Future<void> _startOsDrag(_DragSession session) async {
    final path = session.stagedPath;
    if (path == null) {
      session.osDragStarted = false;
      return;
    }
    final ghost = await _captureDragGhost();
    if (session.finished) {
      ghost?.dispose();
      return;
    }
    if (!WindowsPointerProbe.isPrimaryButtonDown()) {
      ghost?.dispose();
      session.osDragStarted = false;
      _finalizeDragRelease(session);
      return;
    }
    // 应用内拖拽提示收起，交给系统拖拽虚影。
    _hideDragGhost();
    if (mounted) setState(() => _dropFolderPath = null);
    final width = ghost?.width ?? 1;
    final height = ghost?.height ?? 1;
    final hwnd = DragDrop.createDragWindow(width, height);
    var started = false;
    try {
      if (hwnd != 0) {
        if (ghost != null) {
          DragDrop.setDragWindowPixels(
            hwnd,
            ghost.width,
            ghost.height,
            ghost.pixels,
          );
        } else {
          final pixel = calloc.allocate<Uint32>(4);
          try {
            pixel.value = 0;
            DragDrop.setDragWindowPixels(hwnd, 1, 1, pixel);
          } finally {
            calloc.free(pixel);
          }
        }
        final cursor = DragDrop.getCursorPosition();
        DragDrop.moveDragWindow(
          hwnd,
          cursor.x - width ~/ 2,
          cursor.y - height ~/ 2,
        );
        DragDrop.showDragWindow(hwnd);
        DragDrop.startFileDrag(path, hwnd, width ~/ 2, height ~/ 2);
        started = true;
      }
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'remote.dragOut.startFailed',
        error,
        stack,
        {'remoteId': session.remote.id, 'path': session.primary.path},
      );
    } finally {
      if (hwnd != 0) DragDrop.destroyDragWindow(hwnd);
      ghost?.dispose();
      _finishDragSession(cancelPointer: session.pointer);
      if (!started && mounted) {
        _alert(AppLocalizations.of(context)!.remoteActionFailed('dragOut'));
      }
    }
  }

  Future<_GhostBitmap?> _captureDragGhost() async {
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return null;
      final render = _dragGhostKey.currentContext?.findRenderObject();
      if (render is! RenderRepaintBoundary) return null;
      final image = await render.toImage(pixelRatio: 1.0);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data == null) return null;
        final width = image.width;
        final height = image.height;
        if (width <= 0 || height <= 0) return null;
        final pixels = calloc.allocate<Uint32>(4 * width * height);
        final rgba = data.buffer.asUint32List(
          data.offsetInBytes,
          width * height,
        );
        for (var i = 0; i < width * height; i++) {
          final px = rgba[i];
          final r = px & 0xFF;
          final g = (px >> 8) & 0xFF;
          final b = (px >> 16) & 0xFF;
          final a = (px >> 24) & 0xFF;
          pixels[i] = (a << 24) | (r << 16) | (g << 8) | b;
        }
        return _GhostBitmap(width, height, pixels);
      } finally {
        image.dispose();
      }
    } on Object {
      return null;
    }
  }

  void _showDragGhost(_DragSession session) {
    final l10n = AppLocalizations.of(context)!;
    final label = session.entries.length == 1
        ? session.primary.name
        : l10n.transferFileCount(session.entries.length);
    _dragGhostPosition.value = session.position;
    _hideDragGhost();
    final entry = OverlayEntry(
      builder: (_) => Positioned.fill(
        child: IgnorePointer(
          child: Stack(
            children: [
              ValueListenableBuilder<Offset>(
                valueListenable: _dragGhostPosition,
                builder: (_, position, _) => Positioned(
                  left: position.dx + 12,
                  top: position.dy + 12,
                  child: RepaintBoundary(
                    key: _dragGhostKey,
                    child: _DragFeedback(
                      label: label,
                      isDirectory: session.primary.isDirectory,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    _dragGhostEntry = entry;
    Overlay.of(context).insert(entry);
  }

  void _hideDragGhost() {
    _dragGhostEntry?.remove();
    _dragGhostEntry = null;
  }

  void _onRowDragUpdate(Offset globalPosition) {
    final session = _dragSession;
    if (session == null || session.finished || session.osDragStarted) return;
    _updateDragPosition(session, globalPosition);
  }

  void _onRowDragEnd() {
    final session = _dragSession;
    if (session == null || session.finished || session.osDragStarted) return;
    if (Platform.isWindows && WindowsPointerProbe.isPrimaryButtonDown()) return;
    _finalizeDragRelease(session);
  }

  void _onRowDragCancel() {
    final session = _dragSession;
    if (session == null || session.finished || session.osDragStarted) return;
    // 指针移出窗口或系统收回鼠标捕获时 Flutter 会取消手势；只要左键还按着
    // 就继续由轮询接管，等它真正松开或拖出窗口。
    if (Platform.isWindows && WindowsPointerProbe.isPrimaryButtonDown()) return;
    _finalizeDragRelease(session);
  }

  void _finalizeDragRelease(_DragSession session) {
    if (session.finished || session.osDragStarted) return;
    final folder = session.leftWindow ? null : _folderAt(session.position);
    final pendingOutside =
        session.leftWindow &&
        session.stagingStarted &&
        !session.stagingDone &&
        !session.stagingFailed;
    session.abortedOutside = pendingOutside;
    _finishDragSession();
    if (!mounted) return;
    if (folder != null && session.entries.isNotEmpty) {
      unawaited(_moveEntriesToFolder(session.remote, session.entries, folder));
    }
  }

  void _finishDragSession({int? cancelPointer}) {
    final session = _dragSession;
    if (session != null) session.finished = true;
    _dragSession = null;
    _dragPollTimer?.cancel();
    _dragPollTimer = null;
    _hideDragGhost();
    if (cancelPointer != null) {
      // OLE 拖拽期间系统接管了鼠标，Flutter 收不到松手事件；补一个取消事件
      // 让手势识别器复位，否则行会一直停在「拖拽中」。
      GestureBinding.instance.cancelPointer(cancelPointer);
    }
    if (!mounted) return;
    setState(() {
      _stagingName = null;
      _dropFolderPath = null;
    });
  }

  Future<void> _handleOsDrop(
    RemoteConfig? current,
    String targetDir,
    List<String> paths,
  ) async {
    if (paths.isEmpty || current == null) return;
    await _uploadLocalPathsToRemote(current, paths, targetDir);
  }

  /// 把若干远端条目拖进文件夹：走 `RemoteFileMover`，带自身/子目录防护。
  Future<void> _moveEntriesToFolder(
    RemoteConfig remote,
    List<RemoteEntry> entries,
    String targetDir,
  ) async {
    if (entries.isEmpty || targetDir.isEmpty) return;
    final l10n = AppLocalizations.of(context)!;
    final service = ref.read(remoteServiceProvider);
    final mover = service is RemoteFileMover
        ? service as RemoteFileMover
        : null;
    if (mover == null) {
      _alert(l10n.remoteActionUnsupported);
      return;
    }
    final moves = <({String from, String to})>[];
    for (final entry in entries) {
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
    // 目标目录的列表缓存也失效，拖进后点进去才能看到刚移入的条目。
    final targetLocation = (remoteId: remote.id, path: targetDir);
    ref.read(remoteListingCacheProvider).invalidate(targetLocation);
    ref.invalidate(remoteListingProvider(targetLocation));
    ref.read(remoteBrowserProvider.notifier).setSelecting(false);
  }

  /// 把本地文件/文件夹上传到远端目录：递归建目录（含空目录），文件交给传输任务链。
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
    String localName(String path) {
      final normalized = path.trim().replaceAll('\\', '/');
      return p.basename(normalized);
    }

    try {
      Future<void> walk(String localPath, String remotePath) async {
        final type = await FileSystemEntity.type(localPath, followLinks: false);
        if (type == FileSystemEntityType.directory) {
          dirs.add(remotePath);
          await for (final child in Directory(
            localPath,
          ).list(followLinks: false)) {
            final name = localName(child.path);
            if (name.isEmpty) continue;
            await walk(child.path, PathUtils.join(remotePath, name));
          }
        } else if (type == FileSystemEntityType.file) {
          uploads.add((local: localPath, remote: remotePath));
        }
      }

      for (final raw in localPaths) {
        final name = localName(raw);
        if (name.isEmpty) continue;
        await walk(raw, PathUtils.join(remoteDir, name));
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
    final location = (remoteId: remote.id, path: remoteDir);
    if (uploads.isEmpty) {
      unawaited(_refresh(location));
      return;
    }
    final label = uploads.length == 1
        ? localName(uploads.first.local)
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
        if (mounted) unawaited(_refresh(location));
      }
    }());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final browser = ref.watch(remoteBrowserProvider);
    final current = _current(browser);
    final location = current == null
        ? null
        : (remoteId: current.id, path: browser.path);
    final listingAsync = location == null
        ? null
        : ref.watch(remoteListingProvider(location));
    final entries = listingAsync?.asData?.value ?? const <RemoteEntry>[];
    // 容量信息只在根目录底部显示；拿不到（非 TeraCloud 且服务端不报配额、
    // 或请求失败）时整块隐藏。
    final quota = current != null && browser.path.isEmpty
        ? ref.watch(remoteQuotaProvider(current.id)).asData?.value
        : null;
    final sorted = [...entries]
      ..sort((a, b) {
        if (a.isDirectory != b.isDirectory) {
          return a.isDirectory ? -1 : 1;
        }
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    Widget content = current == null || listingAsync == null
        ? EmptyState(
            icon: Icons.devices_outlined,
            title: l10n.remoteSelectDeviceTitle,
            body: l10n.remoteSelectDeviceHint,
            actionLabel: l10n.addRemote,
            onAction: () => context.push('/remote/edit'),
          )
        : listingAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => EmptyState(
              icon: Icons.error_outline,
              title: l10n.loadFailed,
              body: switch (error) {
                AppError(:final summary) => summary,
                _ => error.toString(),
              },
              actionLabel: l10n.retry,
              onAction: () =>
                  _refresh((remoteId: current.id, path: browser.path)),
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
                    itemBuilder: (context, index) {
                      final entry = sorted[index];
                      final dragEntries = !isDesktopInteraction
                          ? null
                          : browser.selecting &&
                                browser.selection.contains(entry.path)
                          ? [
                              for (final item in sorted)
                                if (browser.selection.contains(item.path)) item,
                            ]
                          : [entry];
                      final row = _EntryRow(
                        entry: entry,
                        selecting: browser.selecting,
                        selected: browser.selection.contains(entry.path),
                        onTap: () => _onTap(browser, entry),
                        onToggle: () => ref
                            .read(remoteBrowserProvider.notifier)
                            .toggle(entry.path),
                        onDownload: () => _download(current, entry),
                        onRename: () => _rename(current, entry),
                        onDelete: () => _delete(current, [entry.path]),
                        menu: _menuFor(l10n, current),
                        onMenuSelected: (value) =>
                            _onMenu(value, current, [entry]),
                        dragEntries: dragEntries,
                        dropActive: _dropFolderPath == entry.path,
                        onDragStart: dragEntries == null
                            ? null
                            : (position, pointer) => _startRowDrag(
                                current,
                                dragEntries,
                                entry,
                                position,
                                pointer,
                              ),
                        onDragUpdate: dragEntries == null
                            ? null
                            : _onRowDragUpdate,
                        onDragEnd: dragEntries == null ? null : _onRowDragEnd,
                        onDragCancel: dragEntries == null
                            ? null
                            : _onRowDragCancel,
                      );
                      if (!isDesktopInteraction || !entry.isDirectory) {
                        return row;
                      }
                      return KeyedSubtree(
                        key: _folderKey(entry.path),
                        child: row,
                      );
                    },
                  ),
          );
    if (isDesktopInteraction) {
      content = _buildOsDropArea(current, browser.path, content);
    }

    // 移动端系统返回键 / 返回手势：子目录里退回上一层目录而不是退出应用；
    // 根目录时 canPop 为 true，交给系统退出应用（桌面端无此路径，不受影响）。
    return PopScope(
      canPop: browser.path.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _goParent();
      },
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onMouseBack,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(browser, current, location, entries),
              if (current != null) ...[
                _addressBar(l10n, browser),
                const Divider(height: 1),
              ],
              Expanded(child: content),
              if (_stagingName != null && (_dragSession?.leftWindow ?? false))
                Container(
                  key: const Key('remote-staging-banner'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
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
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
              if (quota != null) _quotaFooter(l10n, quota),
              if (current != null && browser.selecting)
                _selectionBar(l10n, browser, current, sorted),
            ],
          ),
        ),
      ),
    );
  }

  /// 桌面端：从系统资源管理器拖入文件/文件夹到列表区域即可上传。
  Widget _buildOsDropArea(
    RemoteConfig? current,
    String currentPath,
    Widget child,
  ) {
    final theme = Theme.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      decoration: BoxDecoration(
        color: _osHover
            ? theme.colorScheme.primary.withAlpha(10)
            : Colors.transparent,
        border: Border.all(
          color: _osHover
              ? theme.colorScheme.primary.withAlpha(140)
              : Colors.transparent,
        ),
      ),
      child: Opacity(
        opacity: _busy ? 0.82 : 1,
        child: DropTarget(
          enable: current != null,
          onDragEntered: (_) {
            if (mounted) setState(() => _osHover = true);
          },
          onDragExited: (_) {
            if (mounted) setState(() => _osHover = false);
          },
          onDragDone: (details) {
            if (mounted) setState(() => _osHover = false);
            final paths = [
              for (final file in details.files)
                if (file.path.trim().isNotEmpty) file.path,
            ];
            if (paths.isEmpty || current == null) return;
            final folder = _folderAt(details.globalPosition);
            unawaited(_handleOsDrop(current, folder ?? currentPath, paths));
          },
          child: child,
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- 顶栏

  Widget _header(
    RemoteBrowserState browser,
    RemoteConfig? current,
    RemoteLocation? location,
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
                  for (final choice in widget.choices)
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
                  if (id != null) unawaited(_selectChoice(id));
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
          onPressed: _busy || current == null || location == null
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
            onPressed: _busy || current == null
                ? null
                : () => _upload(current, buttonContext),
          ),
        ),
        const SizedBox(width: 6),
        LabeledActionButton(
          key: const Key('remote-refresh'),
          icon: Icons.refresh,
          label: l10n.refresh,
          iconOnly: !roomy,
          loading: _refreshing,
          onPressed: current == null || location == null
              ? null
              : () => _refresh(location),
        ),
      ],
    );
  }

  // -------------------------------------------------------------- 地址栏

  Widget _addressBar(AppLocalizations l10n, RemoteBrowserState browser) {
    final theme = Theme.of(context);
    final controller = ref.read(remoteBrowserProvider.notifier);
    final segments = PathUtils.segments(browser.path);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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

  /// 根目录底部的容量信息条：总容量 / 剩余 / 使用率。
  Widget _quotaFooter(AppLocalizations l10n, RemoteStorageQuota quota) {
    final theme = Theme.of(context);
    return Container(
      key: const Key('remote-quota'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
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
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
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
                    selected.isEmpty
                        ? null
                        : () => _delete(current, selected, showProgress: true),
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

  /// 右键菜单：桌面与移动端一致。
  ///
  /// 原来桌面上还有「复制/剪切/粘贴」（配合剪贴板状态），但那套只对「同目录下
  /// 再来一遍」顺手，跨目录还是得先复制再翻过去粘贴；换成「复制到/移动到」直接
  /// 弹目录选择框，一步到位，也不再需要在状态里维护一份剪贴板。
  List<MenuAction<String>> _menuFor(
    AppLocalizations l10n,
    RemoteConfig current,
  ) {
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
      MenuAction(
        value: 'properties',
        label: l10n.remoteProperties,
        icon: Icons.info_outline,
      ),
    ];
  }

  Future<void> _onMenu(
    String value,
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
      case 'copyTo':
        await _copyOrMoveTo(current, [entry.path], move: false);
      case 'moveTo':
        await _copyOrMoveTo(current, [entry.path], move: true);
      case 'delete':
        await _delete(current, [entry.path]);
      case 'properties':
        await RemotePropertiesDialog.show(
          context,
          remote: current,
          entry: entry,
        );
    }
  }

  void _onTap(RemoteBrowserState browser, RemoteEntry entry) {
    if (browser.selecting) {
      ref.read(remoteBrowserProvider.notifier).toggle(entry.path);
      return;
    }
    if (entry.isDirectory) {
      ref.read(remoteBrowserProvider.notifier).enter(entry.path);
    }
    // 点文件不做事：远端文件没有「打开」这一说，下载/重命名/删除都在
    // 行尾菜单里。这里以前弹「该功能将在后续里程碑提供」，纯粹是噪音。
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
    });
  }

  Future<void> _delete(
    RemoteConfig remote,
    List<String> paths, {
    bool showProgress = false,
  }) async {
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
    if (confirmed != true || !mounted) return;
    // 上一步还没收尾（同一次删除连点两下、或别的写操作在跑）：直接返回。
    if (_busy) {
      showAppAlert(context, l10n.remoteBusyHint);
      return;
    }
    final service = ref.read(remoteServiceProvider);
    final remover = service is RemoteFileRemover
        ? service as RemoteFileRemover
        : null;
    if (remover == null) {
      showAppAlert(context, l10n.remoteActionUnsupported);
      return;
    }
    // 单行菜单里的删除快到看不到进度，仍走静默路径（只有失败才弹提示）；
    // 多选栏的「删除选中」一律开进度框，哪怕这次只选了一项。
    if (!showProgress) {
      final ok = await _mutate(
        'delete',
        () => remover.delete(remote, paths.single),
      );
      if (!mounted) return;
      if (ok) ref.read(remoteBrowserProvider.notifier).setSelecting(false);
      return;
    }
    await _deleteWithProgress(remote, paths, remover);
  }

  /// 多选删除：开着进度框逐项删。
  ///
  /// 进度、失败项和原因都摆在框里；关框之后才退出多选、刷新列表——中途列表
  /// 不动，避免「行突然消失、界面停在空白」这种没有反馈的变化。取消时当前
  /// 这一项会先收尾（HTTP 请求没法撤），从下一项起不再发。
  Future<void> _deleteWithProgress(
    RemoteConfig remote,
    List<String> paths,
    RemoteFileRemover remover,
  ) async {
    setState(() => _busy = true);
    final progress = RemoteDeleteProgress(total: paths.length);
    // 先开框再发请求：第一项就可能失败，原因必须落到框里。
    final closed = RemoteDeleteProgressDialog.show(context, progress);
    try {
      for (final path in paths) {
        if (progress.cancelRequested) break;
        progress.begin(path);
        try {
          await remover.delete(remote, path);
          progress.succeeded(path);
        } on AppError catch (error, stack) {
          AppLogger.instance.exception(
            'ui',
            'remote.delete.failed',
            error,
            stack,
            {'path': path, 'code': error.code ?? ''},
          );
          progress.failed(path, error.summary);
        } on Object catch (error, stack) {
          AppLogger.instance.exception(
            'ui',
            'remote.delete.failed',
            error,
            stack,
            {'path': path},
          );
          progress.failed(path, '$error');
        }
      }
    } finally {
      progress.finish(cancelled: progress.cancelRequested);
    }
    // 全部成功时对话框自己关；有失败或被取消时等用户点「关闭」。
    await closed;
    if (!mounted) return;
    setState(() => _busy = false);
    // 取消/部分失败也会留下已删的项：刷新一次让列表回到服务器上的真实状态。
    final location = _location(ref.read(remoteBrowserProvider));
    ref.read(remoteListingCacheProvider).invalidate(location);
    ref.invalidate(remoteListingProvider(location));
    ref.invalidate(remoteQuotaProvider(location.remoteId));
    // 删完就退出多选：底部工具栏跟着收起，选中项也一并清掉。
    ref.read(remoteBrowserProvider.notifier).setSelecting(false);
  }

  Future<void> _copyOrMoveTo(
    RemoteConfig remote,
    List<String> paths, {
    required bool move,
  }) async {
    final target = await RemoteFolderDialog.show(
      context,
      remote: remote,
      initialPath: ref.read(remoteBrowserProvider).path,
    );
    if (target == null || !mounted) return;
    final ok = await _transfer(remote, paths, target, move: move);
    if (!mounted) return;
    // 成功才收工具栏：取消对话框或服务端报错时，用户还停在多选状态里。
    if (ok) ref.read(remoteBrowserProvider.notifier).setSelecting(false);
  }

  /// 把若干条目复制/移动到 [targetDir]。同名覆盖由服务端 `Overwrite: T` 保证。
  Future<bool> _transfer(
    RemoteConfig remote,
    List<String> paths,
    String targetDir, {
    required bool move,
  }) async {
    return _mutate('transfer', () async {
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
    });
  }

  /// 下载到用户**自己选**的目录：不再默默写进系统下载目录。
  ///
  /// 选择框默认定位到上次选过的目录（记在 Settings 里），没选过才退回系统下载目录。
  Future<void> _download(RemoteConfig remote, RemoteEntry entry) async {
    final l10n = AppLocalizations.of(context)!;
    final store = ref.read(downloadDirStoreProvider);
    final initial = await store.last() ?? await _defaultDownloadDir();
    if (!mounted) return;
    final String? picked;
    try {
      picked = await ref
          .read(pathPickerProvider)
          .pickLocalDirectory(
            initial: initial,
            confirmButtonText: l10n.remoteDownloadPickDir,
          );
    } on PathPickerUnavailable {
      if (mounted) {
        _alert(l10n.pathPickerUnavailable, kind: AppAlertKind.warning);
      }
      return;
    }
    if (picked == null || !mounted) return;
    await store.remember(picked);
    if (!mounted) return;
    // 下载交给传输任务链：进度页里一条条留着（重启后还在），Android 还会挂
    // 前台通知，切页或熄屏都不会中断。这里不等它跑完，页面立刻能继续操作。
    unawaited(
      ref
          .read(transferTasksProvider.notifier)
          .startDownload(
            remote: remote,
            entries: [entry],
            targetDir: picked,
            label: entry.name,
          ),
    );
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
    final anchorRect = menuAnchorBelow(box);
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
      globalAnchor: anchorRect,
    );
    if (choice == null || !mounted) return;

    final targetDir = ref.read(remoteBrowserProvider).path;
    final paths = <String>[];
    if (choice == 'files') {
      final picked = await openFiles();
      if (picked.isEmpty) {
        _alert(l10n.remoteUploadEmpty, kind: AppAlertKind.warning);
        return;
      }
      for (final file in picked) {
        paths.add(file.path);
      }
    } else {
      final dir = await getDirectoryPath();
      if (dir == null) return;
      paths.add(dir);
    }
    if (!mounted) return;
    // 上传交给传输任务链：和下载一样在进度页里显示实时进度、可取消，页面不
    // 用等它跑完。传完刷新一次列表，让新文件出现在当前目录里。
    await _uploadLocalPathsToRemote(remote, paths, targetDir);
  }

  /// 提示统一走对话框：本项目不用底部浮层。
  void _alert(String message, {AppAlertKind kind = AppAlertKind.error}) {
    showAppAlert(context, message, kind: kind);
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
    required this.dropActive,
    this.dragEntries,
    this.onDragStart,
    this.onDragUpdate,
    this.onDragEnd,
    this.onDragCancel,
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

  /// 是否高亮为「拖拽落点文件夹」。
  final bool dropActive;

  /// 桌面端拖拽时携带的条目（多选时是整批）；移动端为 null（不启用拖拽）。
  final List<RemoteEntry>? dragEntries;

  /// 行拖拽开始（指针移动超过阈值）。
  final void Function(Offset globalPosition, int? pointer)? onDragStart;
  final ValueChanged<Offset>? onDragUpdate;
  final VoidCallback? onDragEnd;
  final VoidCallback? onDragCancel;

  @override
  State<_EntryRow> createState() => _EntryRowState();
}

class _EntryRowState extends State<_EntryRow> {
  bool _hovered = false;
  bool _menuOpen = false;
  int? _pointerId;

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
    final dragEnabled = widget.dragEntries != null;
    final background = widget.dropActive
        ? theme.colorScheme.primary.withAlpha(40)
        : widget.selected || _menuOpen
        ? theme.colorScheme.primary.withAlpha(28)
        : _hovered
        ? theme.colorScheme.surfaceContainerHighest.withAlpha(120)
        : Colors.transparent;
    final content = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onSecondaryTapDown: (details) =>
          _openMenu(cursor: details.globalPosition),
      onLongPressStart: (_) => _openMenu(),
      child: Padding(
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
            if (dragEnabled) _dragGrip(context),
          ],
        ),
      ),
    );
    // 拖拽只认鼠标/触控板/触控笔：Windows 触屏上手指滑动仍然滚动列表。
    final interactive = dragEnabled
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            supportedDevices: const {
              PointerDeviceKind.mouse,
              PointerDeviceKind.trackpad,
              PointerDeviceKind.stylus,
              PointerDeviceKind.invertedStylus,
            },
            onPanStart: (details) =>
                widget.onDragStart?.call(details.globalPosition, _pointerId),
            onPanUpdate: (details) =>
                widget.onDragUpdate?.call(details.globalPosition),
            onPanEnd: (_) => widget.onDragEnd?.call(),
            onPanCancel: () => widget.onDragCancel?.call(),
            child: content,
          )
        : content;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        color: background,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            if (event.buttons & kPrimaryButton != 0) {
              _pointerId = event.pointer;
            }
          },
          child: interactive,
        ),
      ),
    );
  }

  Widget _dragGrip(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return SizedBox(
      width: 28,
      child: Center(
        child: Tooltip(
          message: l10n.remoteDragOutHint,
          waitDuration: const Duration(milliseconds: 500),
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

/// 应用内拖拽时跟随指针的小标签。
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
