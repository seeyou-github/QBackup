import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/logging/app_logger.dart';

/// 设置键：日志开关。
const logEnabledSettingKey = 'log.enabled';

/// 日志开关（「我的 → 设置 → 日志」）。
///
/// 关掉时必须彻底静默：既不写文件也不打控制台。所以这里除了持久化，
/// 还要立刻把状态推给 [AppLogger]。
class LogEnabledController extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    try {
      final raw = await ref
          .watch(settingsRepositoryProvider)
          .getString(logEnabledSettingKey);
      final enabled = raw == 'true';
      AppLogger.instance.setEnabled(enabled);
      return enabled;
    } on Object {
      // 读设置失败按「关闭」处理：默认不产生任何输出。
      return false;
    }
  }

  Future<void> set(bool value) async {
    try {
      await future;
    } on Object {
      // 忽略：读取失败也允许写入。
    }
    state = AsyncData(value);
    AppLogger.instance.setEnabled(value);
    AppLogger.instance.info('settings', 'log.toggle', {'enabled': value});
    await ref
        .read(settingsRepositoryProvider)
        .setString(logEnabledSettingKey, value ? 'true' : 'false');
  }
}

final logEnabledProvider = AsyncNotifierProvider<LogEnabledController, bool>(
  LogEnabledController.new,
);
