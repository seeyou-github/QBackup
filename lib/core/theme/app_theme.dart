import 'package:material_ui/material_ui.dart';

class AppTheme {
  const AppTheme._();

  static const seed = Color(0xFF3D6BFF);

  // 主题算一次就缓存：`ColorScheme.fromSeed` 要现算一整套 HCT 调色板，
  // 每取一次多花十几毫秒。原来是 getter，`QBackupApp.build` 每次重建都重算
  // 浅色+深色两套——首帧、主题落地各一遍，白白拖慢启动。
  static final ThemeData light = _build(Brightness.light);
  static final ThemeData dark = _build(Brightness.dark);

  /// 分组卡片底色：从当前页面底色（scheme.surface）往上浮一层。
  ///
  /// 深色往白色混一点，浅色取 M3 的近白容器色；两种主题下卡片都比页面
  /// 底色亮一档，但不会亮到刺眼。
  static Color elevatedSurface(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark
      ? Color.lerp(scheme.surface, Colors.white, 0.06) ?? scheme.surface
      : scheme.surfaceContainerLowest;

  static ThemeData _build(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      visualDensity: VisualDensity.standard,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
        ),
      ),
      // 输入框/下拉框/路径选择框统一成「矩形底色 + 1px 描边」。
      // 之前用的是 M3 默认的下划线样式，在深色底上几乎看不出可编辑区域，
      // 一堆字段连在一起像纯文本。
      inputDecorationTheme: _inputTheme(scheme),
    );
  }

  static InputDecorationTheme _inputTheme(ColorScheme scheme) {
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: color, width: width),
        );

    return InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withAlpha(90),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      border: border(scheme.outlineVariant),
      enabledBorder: border(scheme.outlineVariant),
      focusedBorder: border(scheme.primary, 1.4),
      disabledBorder: border(scheme.outlineVariant.withAlpha(90)),
      errorBorder: border(scheme.error),
      focusedErrorBorder: border(scheme.error, 1.4),
      hintStyle: TextStyle(
        fontSize: 13,
        color: scheme.onSurfaceVariant.withAlpha(170),
      ),
      labelStyle: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
      floatingLabelStyle: TextStyle(fontSize: 12, color: scheme.primary),
      helperStyle: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
      errorStyle: TextStyle(fontSize: 11, color: scheme.error),
    );
  }
}
