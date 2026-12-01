import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';

/// 设置键：主题模式。
const themeModeSettingKey = 'theme.mode';

/// 主题模式（设计文档 §9.9）：持久化在 Settings 表，随配置备份一起导出。
///
/// 读取失败或未加载完成一律退回「跟随系统」，绝不让一个坏设置卡住启动。
class ThemeModeController extends AsyncNotifier<ThemeMode> {
  @override
  Future<ThemeMode> build() async {
    try {
      final raw = await ref
          .watch(settingsRepositoryProvider)
          .getString(themeModeSettingKey);
      return parseThemeMode(raw);
    } on Object {
      return ThemeMode.system;
    }
  }

  Future<void> set(ThemeMode mode) async {
    // 等首次加载落地再改，避免 build 的 future 覆盖用户刚选的值。
    try {
      await future;
    } on Object {
      // 忽略：读取失败也允许写入
    }
    state = AsyncData(mode);
    await ref
        .read(settingsRepositoryProvider)
        .setString(themeModeSettingKey, mode.name);
  }
}

final themeModeProvider = AsyncNotifierProvider<ThemeModeController, ThemeMode>(
  ThemeModeController.new,
);

extension ThemeModeRef on Ref {
  /// 首帧用的同步快照：未加载完成时跟随系统。
  ThemeMode get themeMode => read(themeModeProvider).value ?? ThemeMode.system;
}

ThemeMode parseThemeMode(String? raw) {
  for (final mode in ThemeMode.values) {
    if (mode.name == raw) return mode;
  }
  return ThemeMode.system;
}
