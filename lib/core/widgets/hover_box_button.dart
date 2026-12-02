import 'package:material_ui/material_ui.dart';

/// 带边框与底色的方形图标按钮，鼠标悬浮时整体提亮。
///
/// 为什么不用 `IconButton.outlined`：M3 的 outlined 按钮在深色主题下几乎
/// 看不出来（边框与背景同色），而设计稿要求「有明确的圆角矩形边界 + 悬浮
/// 反馈」。这里自己画一层 [AnimatedContainer]，边框/底色/前景色都跟着悬浮
/// 状态走，主题切换不用改调用点。
class HoverBoxButton extends StatefulWidget {
  const HoverBoxButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 36,
    this.iconSize = 20,
    this.radius = 10,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;
  final double radius;

  @override
  State<HoverBoxButton> createState() => _HoverBoxButtonState();
}

class _HoverBoxButtonState extends State<HoverBoxButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = widget.onPressed != null;
    final border = !enabled
        ? scheme.outlineVariant.withAlpha(80)
        : _hovered
        ? scheme.primary.withAlpha(160)
        : scheme.outlineVariant;
    final background = !enabled
        ? Colors.transparent
        : _hovered
        ? scheme.primary.withAlpha(28)
        : scheme.surfaceContainerHighest.withAlpha(120);
    final foreground = !enabled
        ? scheme.onSurfaceVariant.withAlpha(120)
        : _hovered
        ? scheme.primary
        : scheme.onSurface;

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(widget.radius),
              border: Border.all(color: border),
            ),
            child: Icon(widget.icon, size: widget.iconSize, color: foreground),
          ),
        ),
      ),
    );
  }
}
