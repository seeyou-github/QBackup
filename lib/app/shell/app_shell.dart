import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/generated/app_localizations.dart';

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

    if (_isDesktop) {
      return Scaffold(
        appBar: AppBar(title: Text(labels[index])),
        body: Row(
          children: [
            NavigationRail(
              minWidth: 88,
              selectedIndex: index,
              onDestinationSelected: _select,
              labelType: NavigationRailLabelType.all,
              selectedIconTheme: const IconThemeData(size: 24),
              unselectedIconTheme: const IconThemeData(size: 24),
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
            Expanded(child: navigationShell),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(labels[index])),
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
