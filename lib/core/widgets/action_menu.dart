import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// 是否按桌面端交互处理（右键菜单、悬浮按钮）。
bool get isDesktopInteraction =>
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.linux ||
    defaultTargetPlatform == TargetPlatform.macOS;

/// 一条上下文菜单项；同一个列表同时供桌面端弹出菜单与移动端底部面板使用。
class MenuAction<T> {
  const MenuAction({
    required this.value,
    required this.label,
    this.icon,
    this.destructive = false,
    this.enabled = true,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool destructive;
  final bool enabled;
}

/// 弹出上下文菜单。
///
/// 桌面端用 `showMenu` 定位到鼠标处；移动端（或显式要求）用底部面板，
/// 因为长按弹出的小浮层在窄屏上很难点准。
Future<T?> showActionMenu<T>(
  BuildContext context, {
  required List<MenuAction<T>> actions,
  Offset? globalPosition,
  bool forceSheet = false,
}) {
  if (forceSheet || !isDesktopInteraction || globalPosition == null) {
    return _showSheet<T>(context, actions);
  }
  return _showPopup<T>(context, actions, globalPosition);
}

/// 在指定坐标弹出浮层菜单，不区分平台。
///
/// 远端页的行内菜单要求「桌面端在鼠标右侧、移动端在选中项下方」，两者都是
/// 浮层而不是底部面板，所以这里绕开 [showActionMenu] 的平台分流。
Future<T?> showActionPopup<T>(
  BuildContext context, {
  required List<MenuAction<T>> actions,
  required Offset anchor,
}) => _showPopup<T>(context, actions, anchor);

Future<T?> _showPopup<T>(
  BuildContext context,
  List<MenuAction<T>> actions,
  Offset globalPosition,
) async {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final scheme = Theme.of(context).colorScheme;
  final position = RelativeRect.fromRect(
    Rect.fromPoints(globalPosition, globalPosition),
    Offset.zero & overlay.size,
  );
  return showMenu<T>(
    context: context,
    position: position,
    items: [
      for (final action in actions)
        PopupMenuItem<T>(
          value: action.value,
          enabled: action.enabled,
          height: 40,
          child: Row(
            children: [
              if (action.icon != null) ...[
                Icon(
                  action.icon,
                  size: 18,
                  color: action.destructive
                      ? scheme.error
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
              ],
              Text(
                action.label,
                style: TextStyle(
                  color: action.destructive ? scheme.error : null,
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

Future<T?> _showSheet<T>(BuildContext context, List<MenuAction<T>> actions) {
  final scheme = Theme.of(context).colorScheme;
  return showModalBottomSheet<T>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final action in actions)
            ListTile(
              enabled: action.enabled,
              leading: action.icon == null ? null : Icon(action.icon),
              title: Text(
                action.label,
                style: TextStyle(
                  color: action.destructive ? scheme.error : null,
                ),
              ),
              onTap: () => Navigator.of(sheetContext).pop(action.value),
            ),
        ],
      ),
    ),
  );
}

/// 把子组件的「右键 / 长按」统一成一次菜单调用。
class ContextMenuRegion extends StatelessWidget {
  const ContextMenuRegion({
    super.key,
    required this.child,
    required this.actions,
    required this.onSelected,
    this.forceSheet = false,
    this.onTap,
    this.onDoubleTap,
    this.behavior = HitTestBehavior.opaque,
  });

  final Widget child;
  final List<MenuAction<String>> actions;
  final ValueChanged<String> onSelected;
  final bool forceSheet;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final HitTestBehavior behavior;

  Future<void> _open(BuildContext context, Offset position) async {
    final value = await showActionMenu<String>(
      context,
      actions: actions,
      globalPosition: position,
      forceSheet: forceSheet,
    );
    if (value != null) onSelected(value);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: behavior,
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      onSecondaryTapDown: (details) => _open(context, details.globalPosition),
      onLongPressStart: (details) => _open(context, details.globalPosition),
      child: child,
    );
  }
}
