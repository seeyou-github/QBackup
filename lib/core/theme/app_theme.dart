import 'package:material_ui/material_ui.dart';

class AppTheme {
  const AppTheme._();

  static const seed = Color(0xFF3D6BFF);

  static ThemeData get light => _build(Brightness.light);
  static ThemeData get dark => _build(Brightness.dark);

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
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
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
