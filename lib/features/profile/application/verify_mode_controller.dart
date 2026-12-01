import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../data/verify/matrix.dart';

/// 设置键：校验强度。
const verifyModeSettingKey = 'verify.mode';

/// 全局校验强度（设计文档 §6.6 L4）：默认 `fast`（抽样回读），
/// 用户可在「我的」里切换为 `strict`（全量回读比对）。
///
/// 取值持久化在 Settings 表，重启后保持；读取失败一律退回 `fast`，
/// 不能让一个坏设置把每次运行都拖成全量回读。
class VerifyModeController extends AsyncNotifier<VerifyMode> {
  @override
  Future<VerifyMode> build() async {
    try {
      final raw = await ref
          .watch(settingsRepositoryProvider)
          .getString(verifyModeSettingKey);
      return parseVerifyMode(raw);
    } on Object {
      return VerifyMode.fast;
    }
  }

  Future<void> set(VerifyMode mode) async {
    // 等首次加载落地再改：否则 build 的 future 晚一步完成，会把用户刚选的
    // 值覆盖回旧值。加载失败也允许写入（state 已是 AsyncError，直接改）。
    try {
      await future;
    } on Object {
      // 忽略：设置读取失败时仍然让用户的选择生效
    }
    state = AsyncData(mode);
    await ref
        .read(settingsRepositoryProvider)
        .setString(verifyModeSettingKey, mode.name);
  }
}

final verifyModeProvider =
    AsyncNotifierProvider<VerifyModeController, VerifyMode>(
      VerifyModeController.new,
    );

extension VerifyModeRef on Ref {
  /// 运行期读取用的同步快照：还没加载完就按 `fast` 处理。
  VerifyMode get verifyMode =>
      read(verifyModeProvider).value ?? VerifyMode.fast;
}

VerifyMode parseVerifyMode(String? raw) {
  for (final mode in VerifyMode.values) {
    if (mode.name == raw) return mode;
  }
  return VerifyMode.fast;
}
