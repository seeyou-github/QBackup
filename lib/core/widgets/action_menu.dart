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
/// [globalPosition] 用于「在鼠标处弹出」：菜单从该点向右下展开。
/// [globalAnchor] 用于「贴住某个按钮弹出」：传按钮自身的边界（配合
/// [menuAnchorBelow]），菜单会按按钮在窗口里的位置自动左/右对齐，而不是一律
/// 向右展开、再被窗口边缘挤回去。
///
/// 桌面端用 `showMenu` 定位；移动端（或显式要求）用底部面板，因为长按弹出的
/// 小浮层在窄屏上很难点准。
Future<T?> showActionMenu<T>(
  BuildContext context, {
  required List<MenuAction<T>> actions,
  Offset? globalPosition,
  Rect? globalAnchor,
  bool forceSheet = false,
}) {
  final anchor =
      globalAnchor ??
      (globalPosition == null
          ? null
          : Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 0, 0));
  if (forceSheet || !isDesktopInteraction || anchor == null) {
    return _showSheet<T>(context, actions);
  }
  return _showPopup<T>(context, actions, anchor);
}

/// 在指定坐标弹出浮层菜单，不区分平台。
///
/// 远端页的行内菜单要求「桌面端在鼠标右侧、移动端在选中项下方」，两者都是
/// 浮层而不是底部面板，所以这里绕开 [showActionMenu] 的平台分流。
Future<T?> showActionPopup<T>(
  BuildContext context, {
  required List<MenuAction<T>> actions,
  required Offset anchor,
}) =>
    _showPopup<T>(context, actions, Rect.fromLTWH(anchor.dx, anchor.dy, 0, 0));

/// 「贴住某个控件弹出」用的锚点：上边贴着控件底边（留 [gap]），左右边与控件
/// 对齐。左右边同时给出，`showMenu` 才会判断该往哪边展开——只给右下角一个点
/// 的话它一律向右铺，贴着窗口右边就只剩被挤回去一条路。
Rect? menuAnchorBelow(RenderBox? box, {double gap = 2}) {
  if (box == null || !box.hasSize) return null;
  final topLeft = box.localToGlobal(Offset.zero);
  final bottom = topLeft.dy + box.size.height + gap;
  return Rect.fromLTRB(topLeft.dx, bottom, topLeft.dx + box.size.width, bottom);
}

Future<T?> _showPopup<T>(
  BuildContext context,
  List<MenuAction<T>> actions,
  Rect globalAnchor,
) async {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final scheme = Theme.of(context).colorScheme;
  // 锚点是 `localToGlobal` 出来的窗口坐标，而 `showMenu` 的 position 相对的是
  // 导航器的 Overlay——两者并不重合：外壳的左侧导航栏（88）与顶栏（56）画在
  // 页面 Overlay 之外，页面里的 Overlay 从它们右下角才开始。直接混用，菜单就会
  // 整体右下偏移（下 56、右 89），再被 Overlay 右边缘挤回来，看起来跟按钮
  // 「不挨着」。所以先换算到 Overlay 坐标系。
  final local = Rect.fromPoints(
    overlay.globalToLocal(globalAnchor.topLeft),
    overlay.globalToLocal(globalAnchor.bottomRight),
  );
  final position = RelativeRect.fromRect(local, Offset.zero & overlay.size);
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
