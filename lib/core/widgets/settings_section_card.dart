import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// 设置类页面通用的分组卡片：分类标题 + 圆角矩形容器。
///
/// 同类设置放在同一张卡片里；卡片底色基于页面底色上浮一档，深浅色主题
/// 都用 [AppTheme.elevatedSurface] 推导，避免各自写一套魔法色值。
class SettingsSectionCard extends StatelessWidget {
  const SettingsSectionCard({
    super.key,
    required this.title,
    required this.children,
  });

  /// 分类标题，显示在卡片上方。
  final String title;

  /// 这一类下面的设置项，按顺序竖排。
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              title,
              style: theme.textTheme.labelLarge?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: AppTheme.elevatedSurface(scheme),
              borderRadius: BorderRadius.circular(12),
            ),
            // ListTile 的水波纹画在最近的 Material 上。不在这里垫一层透明的
            // Material，它就会画到 DecoratedBox 外面那层、被卡片底色盖住；新版
            // Flutter 在测试里直接断言报错。Material 必须放在 DecoratedBox
            // 里面——放到外面照样会被盖住。
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
