import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';

/// 「是否走系统代理」（「我的 → 设置 → 网络」）。
///
/// 默认开启：Windows 上开着代理软件的用户不用先来改设置；没装代理的人读到的
/// 系统代理是空的，开关开着也只是直连。读取失败一律按「开」处理——直连可能
/// 还是连不上，但至少不会因为一个读不到的设置把网络链路堵死。
class ProxySettingsController extends AsyncNotifier<bool> {
  /// Settings 表里的键；只存 `on` / `off`，缺省视为开。
  static const settingKey = 'net.systemProxy';

  @override
  Future<bool> build() async {
    try {
      final raw = await ref
          .watch(settingsRepositoryProvider)
          .getString(settingKey);
      return raw != 'off';
    } on Object {
      return true;
    }
  }

  Future<void> set(bool enabled) async {
    state = AsyncData(enabled);
    try {
      await ref
          .read(settingsRepositoryProvider)
          .setString(settingKey, enabled ? 'on' : 'off');
    } on Object {
      // 写不进去就只在本次会话生效：开关本身已经变了，不该回滚成旧状态。
    }
  }
}

final proxySettingsProvider =
    AsyncNotifierProvider<ProxySettingsController, bool>(
      ProxySettingsController.new,
    );

extension ProxySettingsRef on Ref {
  /// 同步快照：还没读到设置时按「开」算（也就是默认行为）。
  bool get systemProxyEnabled => read(proxySettingsProvider).value ?? true;
}
