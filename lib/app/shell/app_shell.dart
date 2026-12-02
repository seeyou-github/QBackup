import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/hover_box_button.dart';
import '../../l10n/generated/app_localizations.dart';

/// 应用外壳：桌面端左侧常驻导航栏 + 右侧面板自带顶栏；移动端底部导航 + AppBar。
///
/// 顶栏归属（重要）：根页面（任务/进度/远端/我的）的标题由外壳渲染在右侧面板顶部，
/// 二级页面则保留自己的 [AppBar]（自带返回箭头）。二者互斥，不会出现双顶栏。
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  static const _icons = [
    Icons.checklist_outlined,
    Icons.swap_vert,
    Icons.cloud_outlined,
    Icons.person_outline,
  ];

  static const _selectedIcons = [
    Icons.checklist,
    Icons.swap_vert,
    Icons.cloud,
    Icons.person,
  ];

  /// 由外壳渲染顶栏的根路径；其余路径都是二级页面，自带 AppBar。
  static const _rootPaths = {'/tasks', '/progress', '/remote', '/profile'};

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
    final router = GoRouter.of(context);
    if (router.canPop()) router.pop();
  }

  List<String> _labels(AppLocalizations l10n) => [
    l10n.navTasks,
    l10n.navProgress,
    l10n.navRemote,
    l10n.navProfile,
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final labels = _labels(l10n);
    final index = navigationShell.currentIndex;

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) => _onPointerDown(context, event),
      child: _isDesktop
          ? _buildDesktop(context, l10n, labels, index)
          : _buildMobile(context, l10n, labels, index),
    );
  }

  Widget _buildDesktop(
    BuildContext context,
    AppLocalizations l10n,
    List<String> labels,
    int index,
  ) {
    final scheme = Theme.of(context).colorScheme;
    // 取最深层匹配的完整 location：'/tasks/edit' 这类二级页面不在根路径集合里，
    // 由页面自己的 AppBar 提供标题与返回箭头，外壳不再重复画一条顶栏。
    final location = GoRouter.of(context).state.uri.path;
    final isRoot = _rootPaths.contains(location);

    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            minWidth: 88,
            selectedIndex: index,
            onDestinationSelected: _select,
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
              for (var i = 0; i < labels.length; i++)
                NavigationRailDestination(
                  icon: Icon(_icons[i]),
                  selectedIcon: Icon(_selectedIcons[i]),
                  label: Text(labels[i]),
                ),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: Column(
              children: [
                if (isRoot)
                  _ShellTopBar(
                    title: labels[index],
                    actions: switch (index) {
                      // 0 = 任务、2 = 远端：右上角各有一个「新建」入口，
                      // 都是带边框与悬浮效果的圆角方形按钮。
                      0 => [
                        HoverBoxButton(
                          key: const Key('shell-add-task'),
                          tooltip: l10n.newTask,
                          icon: Icons.add,
                          onPressed: () => context.push('/tasks/edit'),
                        ),
                      ],
                      2 => [
                        HoverBoxButton(
                          key: const Key('shell-add-remote'),
                          tooltip: l10n.addRemote,
                          icon: Icons.add,
                          onPressed: () => context.push('/remote/edit'),
                        ),
                      ],
                      _ => const <Widget>[],
                    },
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
    AppLocalizations l10n,
    List<String> labels,
    int index,
  ) {
    return Scaffold(
      appBar: AppBar(
        title: Text(labels[index]),
        actions: [
          // 移动端没有右侧面板顶栏，新建入口放在 AppBar 右侧，
          // 与桌面端的圆角方形按钮保持一致。
          if (index == 0)
            HoverBoxButton(
              key: const Key('shell-add-task-mobile'),
              tooltip: l10n.newTask,
              icon: Icons.add,
              onPressed: () => context.push('/tasks/edit'),
            ),
          if (index == 2)
            HoverBoxButton(
              key: const Key('shell-add-remote-mobile'),
              tooltip: l10n.addRemote,
              icon: Icons.add,
              onPressed: () => context.push('/remote/edit'),
            ),
          const SizedBox(width: 12),
        ],
      ),
      body: navigationShell,
      bottomNavigationBar: NavigationBar(
        height: 64,
        selectedIndex: index,
        onDestinationSelected: _select,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: [
          for (var i = 0; i < labels.length; i++)
            NavigationDestination(
              icon: Icon(_icons[i], size: 22),
              selectedIcon: Icon(_selectedIcons[i], size: 22),
              label: labels[i],
            ),
        ],
      ),
    );
  }
}

/// 右侧面板顶栏：左侧页面标题，右侧页面级操作（目前只有「新建任务」）。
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
