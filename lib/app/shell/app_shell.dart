import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/hover_box_button.dart';
import '../../features/profile/application/hide_compress_controller.dart';
import '../../features/progress/presentation/clear_progress_records.dart';
import '../../l10n/generated/app_localizations.dart';
import '../notification_permission_host.dart';
import 'retry_prompt_host.dart';

/// 应用外壳：桌面端左侧常驻导航栏 + 右侧面板自带顶栏；移动端底部导航 + AppBar。
///
/// 顶栏归属（重要）：根页面（压缩/同步/进度/远端/我的）的标题由外壳渲染在右侧
/// 面板顶部，二级页面则保留自己的 [AppBar]（自带返回箭头）。二者互斥，
/// 不会出现双顶栏。
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  /// 分支顺序：压缩、同步、进度、远端、我的。
  static const _icons = [
    Icons.folder_zip_outlined,
    Icons.checklist_outlined,
    Icons.swap_vert,
    Icons.cloud_outlined,
    Icons.person_outline,
  ];

  static const _selectedIcons = [
    Icons.folder_zip,
    Icons.checklist,
    Icons.swap_vert,
    Icons.cloud,
    Icons.person,
  ];

  /// 移动端把「压缩」放到「同步」右边：底部导航空间横向排列，
  /// 用户先看到的应该是最常用的同步。
  static const _mobileOrder = [1, 0, 2, 3, 4];

  /// 桌面端的显示顺序；隐藏压缩页时去掉分支 0。
  static const _desktopOrder = [0, 1, 2, 3, 4];
  static const _desktopOrderWithoutCompress = [1, 2, 3, 4];
  static const _mobileOrderWithoutCompress = [1, 2, 3, 4];

  /// 由外壳渲染顶栏的根路径；其余路径都是二级页面，自带 AppBar。
  static const _rootPaths = {
    '/compress',
    '/tasks',
    '/progress',
    '/remote',
    '/profile',
  };

  /// 这些根页面自带顶栏（标题 + 页面级操作同处一行），外壳不再重复渲染。
  /// 远端页需要把设备下拉与三个操作按钮和标题排在同一行，交给页面自己画；
  /// 移动端同样交给页面自己画（只是隐藏「远端」标题，给下拉框留出更多宽度）。
  static const _selfTopBarPaths = {'/remote'};

  bool get _isDesktop =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.macOS;

  void _select(int index) {
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  /// 鼠标侧键「后退」：桌面端全局返回上一页。
  void _onPointerDown(BuildContext context, PointerDownEvent event) {
    if (event.buttons & kBackMouseButton == 0) return;
    // 远端页把侧键用作「返回上一层目录」；这里再 pop 会顺手关掉别的分支页。
    if (GoRouterState.of(context).uri.path == '/remote') return;
    final router = GoRouter.of(context);
    if (router.canPop()) router.pop();
  }

  List<String> _labels(AppLocalizations l10n) => [
    l10n.navCompress,
    l10n.navTasks,
    l10n.navProgress,
    l10n.navRemote,
    l10n.navProfile,
  ];

  /// 每个分类的「新建」入口与文案：压缩建压缩任务，同步建同步任务。
  Widget? _addButton(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    int branch, {
    required bool mobile,
  }) {
    return switch (branch) {
      0 => HoverBoxButton(
        key: Key(mobile ? 'shell-add-compress-mobile' : 'shell-add-compress'),
        tooltip: l10n.newCompressTask,
        icon: Icons.add,
        onPressed: () => context.push('/compress/edit'),
      ),
      1 => HoverBoxButton(
        key: Key(mobile ? 'shell-add-task-mobile' : 'shell-add-task'),
        tooltip: l10n.newTask,
        icon: Icons.add,
        onPressed: () => context.push('/tasks/edit'),
      ),
      // 进度页没有「新建」，右上是「清空」：根页面里唯一一个破坏性操作，
      // 所以走确认框，不做成随手一点。
      2 => HoverBoxButton(
        key: Key(
          mobile ? 'shell-clear-progress-mobile' : 'shell-clear-progress',
        ),
        tooltip: l10n.progressClear,
        icon: Icons.delete_sweep_outlined,
        onPressed: () => clearProgressRecords(context, ref),
      ),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final labels = _labels(l10n);
    final index = navigationShell.currentIndex;

    return NotificationPermissionHost(
      child: RetryPromptHost(
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) => _onPointerDown(context, event),
          child: _isDesktop
              ? _buildDesktop(context, ref, l10n, labels, index)
              : _buildMobile(context, ref, l10n, labels, index),
        ),
      ),
    );
  }

  Widget _buildDesktop(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    List<String> labels,
    int index,
  ) {
    final scheme = Theme.of(context).colorScheme;
    // 取最深层匹配的完整 location：'/tasks/edit' 这类二级页面不在根路径集合里，
    // 由页面自己的 AppBar 提供标题与返回箭头，外壳不再重复画一条顶栏。
    final location = GoRouter.of(context).state.uri.path;
    final isRoot = _rootPaths.contains(location);
    final addButton = _addButton(context, ref, l10n, index, mobile: false);
    // 隐藏压缩页时导航项少一个：Rail 的 selectedIndex 是「第几项」，
    // 不是 branch 索引，两套编号必须分开算，否则会选中相邻分类。
    final compressHidden = ref.watch(compressPageHiddenProvider);
    final order = compressHidden ? _desktopOrderWithoutCompress : _desktopOrder;
    final selected = order.indexOf(index);

    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            minWidth: 88,
            selectedIndex: selected < 0 ? null : selected,
            onDestinationSelected: (position) => _select(order[position]),
            labelType: NavigationRailLabelType.all,
            // 必须显式给颜色：NavigationRail 的 iconTheme 是整体替换而不是与默认值
            // 合并，只传 size 会把默认的 onSurfaceVariant 一起丢掉，深色主题下图标
            // 就变成近乎全黑的「看不清」。
            selectedIconTheme: IconThemeData(
              size: 24,
              color: scheme.onSecondaryContainer,
            ),
            unselectedIconTheme: IconThemeData(
              size: 24,
              color: scheme.onSurfaceVariant,
            ),
            selectedLabelTextStyle: TextStyle(
              fontSize: 12,
              color: scheme.onSurface,
            ),
            unselectedLabelTextStyle: TextStyle(
              fontSize: 12,
              color: scheme.onSurfaceVariant,
            ),
            destinations: [
              for (final branch in order)
                NavigationRailDestination(
                  icon: Icon(_icons[branch]),
                  selectedIcon: Icon(_selectedIcons[branch]),
                  label: Text(labels[branch]),
                ),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: Column(
              children: [
                if (isRoot && !_selfTopBarPaths.contains(location))
                  _ShellTopBar(
                    title: labels[index],
                    // 远端页的「新建文件夹 / 上传 / 刷新」在页面自己的顶栏里，
                    // 外壳只保留当前分类的「新建」。
                    actions: [?addButton],
                  ),
                Expanded(child: navigationShell),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobile(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    List<String> labels,
    int index,
  ) {
    final compressHidden = ref.watch(compressPageHiddenProvider);
    final order = compressHidden ? _mobileOrderWithoutCompress : _mobileOrder;
    final position = order.indexOf(index);
    final addButton = _addButton(context, ref, l10n, index, mobile: true);
    final location = GoRouter.of(context).state.uri.path;
    // 与桌面端一致：只有根页面由外壳渲染顶栏；二级页面自带 AppBar，
    // 远端页的顶栏由页面自己画（移动端隐藏「远端」标题，给下拉框留宽度）。
    final isRoot = _rootPaths.contains(location);
    final selfTopBar = _selfTopBarPaths.contains(location);
    return Scaffold(
      appBar: isRoot && !selfTopBar
          ? AppBar(
              title: Text(labels[index]),
              actions: [
                // 移动端没有右侧面板顶栏，新建入口放在 AppBar 右侧，
                // 与桌面端的圆角方形按钮保持一致。
                ?addButton,
                const SizedBox(width: 12),
              ],
            )
          : null,
      body: navigationShell,
      bottomNavigationBar: NavigationBar(
        height: 64,
        selectedIndex: position < 0 ? 0 : position,
        onDestinationSelected: (i) => _select(order[i]),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: [
          for (final branch in order)
            NavigationDestination(
              icon: Icon(_icons[branch], size: 22),
              selectedIcon: Icon(_selectedIcons[branch], size: 22),
              label: labels[branch],
            ),
        ],
      ),
    );
  }
}

/// 右侧面板顶栏：左侧页面标题，右侧页面级操作（新建压缩任务 / 新建任务）。
class _ShellTopBar extends StatelessWidget {
  const _ShellTopBar({required this.title, this.actions = const []});

  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: const Key('shell-top-bar'),
      height: 56,
      padding: const EdgeInsets.only(left: 16, right: 8),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: theme.colorScheme.outlineVariant, width: 1),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}
