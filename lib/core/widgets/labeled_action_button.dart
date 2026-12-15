import 'package:material_ui/material_ui.dart';

import 'button_spinner.dart';

/// 图标 + 文字的圆角操作按钮（顶栏用）。
///
/// 为什么不用 `FilledButton.tonalIcon` / `OutlinedButton.icon`：M3 的默认
/// 高度是 40、内边距也大，塞进 56 高的顶栏会显得臃肿；设计稿要求的是
/// 32 高的紧凑按钮，且「主操作」用主色实心、其余用描边。这里自己画一层
/// [AnimatedContainer]，边框/底色/前景色都跟着悬浮与禁用状态走。
class LabeledActionButton extends StatefulWidget {
  const LabeledActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.iconOnly = false,
    this.loading = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  /// 操作进行中：图标换成转圈动画并忽略点击，但保持按钮原有亮度，不显得「被禁用」。
  final bool loading;

  /// 主操作：主色实心。设计稿里只有「新建文件夹」是这个样式。
  final bool primary;

  /// 窄屏兜底：只显示图标，文字退到 tooltip。
  final bool iconOnly;

  @override
  State<LabeledActionButton> createState() => _LabeledActionButtonState();
}

class _LabeledActionButtonState extends State<LabeledActionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = widget.onPressed != null;
    final interactive = enabled && !widget.loading;
    final hovered = interactive && _hovered;

    late final Color background;
    late final Color border;
    late final Color foreground;
    if (widget.primary) {
      background = hovered
          ? Color.alphaBlend(scheme.onPrimary.withAlpha(28), scheme.primary)
          : scheme.primary;
      border = background;
      foreground = scheme.onPrimary;
    } else if (hovered) {
      background = scheme.surfaceContainerHigh;
      border = scheme.primary.withAlpha(160);
      foreground = scheme.primary;
    } else {
      background = scheme.surfaceContainerHighest.withAlpha(110);
      border = scheme.outlineVariant;
      foreground = scheme.onSurface;
    }

    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.loading)
          ButtonSpinner(size: 14, color: foreground)
        else
          Icon(
            widget.icon,
            size: 16,
            color: widget.primary ? foreground : foreground.withAlpha(220),
          ),
        if (!widget.iconOnly) ...[
          const SizedBox(width: 6),
          Text(
            widget.label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: foreground,
            ),
          ),
        ],
      ],
    );

    return Tooltip(
      message: widget.label,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: interactive
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: interactive ? widget.onPressed : null,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 120),
            opacity: enabled ? 1 : 0.45,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              height: 32,
              padding: EdgeInsets.symmetric(
                horizontal: widget.iconOnly ? 8 : 10,
              ),
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: border),
              ),
              child: Center(widthFactor: 1, heightFactor: 1, child: content),
            ),
          ),
        ),
      ),
    );
  }
}
