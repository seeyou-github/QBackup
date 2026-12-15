import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/platform/device_name.dart';
import '../../../core/security/local_field_codec.dart';
import '../../../domain/models/lan_settings.dart';
import '../../../data/lan/pairing.dart';

/// 局域网设置（「设置 → 局域网」）。
///
/// 读写 `settings` 段的 4 个键；首次缺失的默认值（本机名称、随机配对码、
/// 接收根目录）在 build 时落盘。配对码明文只在内存里，落盘一律密封。
class LanSettingsController extends AsyncNotifier<LanSettings> {
  @override
  Future<LanSettings> build() async {
    final repo = ref.watch(settingsRepositoryProvider);
    Map<String, String> values = const {};
    try {
      values = await repo.readAll();
    } on Object {
      // 配置读不出来：按全部缺省处理，下面写默认值失败也不拦页面。
    }
    final enabled = values[lanEnabledKey]?.trim().toLowerCase() != 'false';
    var dirtyName = false;
    var name = (values[lanDeviceNameKey] ?? '').trim();
    if (name.isEmpty) {
      name = await defaultLanDeviceName();
      dirtyName = true;
    }
    if (name.runes.length > 40) {
      name = String.fromCharCodes(name.runes.take(40));
      dirtyName = true;
    }
    var dirtyCode = false;
    // 界面展示/存储保留用户输入原大小写；协议侧归一化时仍忽略大小写与分隔符。
    var code = unsealField(values[lanPairingCodeSealedKey] ?? '').trim();
    if (!isValidPairingCode(code)) {
      code = generatePairingCode();
      dirtyCode = true;
    }
    var dirtyRoot = false;
    var root = (values[lanReceiveRootKey] ?? '').trim();
    if (root.isEmpty) {
      root = await defaultLanReceiveRoot();
      dirtyRoot = true;
    } else if (await isLegacyLanReceiveRoot(root)) {
      // 旧版本自动写入的默认目录：跟随新默认值迁移；用户改过的路径不动。
      final next = await defaultLanReceiveRoot();
      if (next != root) {
        root = next;
        dirtyRoot = true;
      }
    }
    try {
      if (dirtyName) await repo.setString(lanDeviceNameKey, name);
      if (dirtyCode) {
        await repo.setString(lanPairingCodeSealedKey, sealField(code));
      }
      if (dirtyRoot) await repo.setString(lanReceiveRootKey, root);
    } on Object {
      // 默认值落盘失败（只读配置等）：本次会话仍可用内存值。
    }
    return LanSettings(
      enabled: enabled,
      deviceName: name,
      pairingCode: code,
      receiveRoot: root,
    );
  }

  Future<LanSettings> _current() async {
    try {
      return await future;
    } on Object {
      return state.value ??
          LanSettings(
            enabled: true,
            deviceName: await defaultLanDeviceName(),
            pairingCode: generatePairingCode(),
            receiveRoot: await defaultLanReceiveRoot(),
          );
    }
  }

  Future<void> setEnabled(bool enabled) async {
    final current = await _current();
    final next = current.copyWith(enabled: enabled);
    state = AsyncData(next);
    await ref
        .read(settingsRepositoryProvider)
        .setString(lanEnabledKey, enabled ? 'true' : 'false');
  }

  /// 保存本机名称；留空恢复默认值。
  Future<void> setDeviceName(String raw) async {
    final current = await _current();
    var name = raw.trim();
    if (name.isEmpty) name = await defaultLanDeviceName();
    if (name.codeUnits.any((unit) => unit < 0x20 || unit == 0x7f)) {
      throw const AppError(
        AppErrorCategory.config,
        code: 'lan.name.invalid',
        message: '名称不能包含控制字符',
      );
    }
    if (name.runes.length > 40) {
      throw const AppError(
        AppErrorCategory.config,
        code: 'lan.name.invalid',
        message: '名称不能超过 40 个字符',
      );
    }
    final next = current.copyWith(deviceName: name);
    state = AsyncData(next);
    await ref
        .read(settingsRepositoryProvider)
        .setString(lanDeviceNameKey, name);
  }

  /// 设置自定义配对码：非空且不超过 64 个字符；保留输入原大小写，仅在协议
  /// 派生密钥时按归一化形式（大写/去分隔符）比对。
  Future<void> setPairingCode(String raw) async {
    final code = raw.trim();
    if (!isValidPairingCode(code)) {
      throw const AppError(
        AppErrorCategory.config,
        code: 'lan.pairingCode.invalid',
        message: '配对码不能为空，且不超过 64 个字符',
      );
    }
    final current = await _current();
    final next = current.copyWith(pairingCode: code);
    state = AsyncData(next);
    await ref
        .read(settingsRepositoryProvider)
        .setString(lanPairingCodeSealedKey, sealField(code));
  }

  /// 重新生成随机配对码并返回新码。
  Future<String> regeneratePairingCode() async {
    final code = generatePairingCode();
    final current = await _current();
    final next = current.copyWith(pairingCode: code);
    state = AsyncData(next);
    await ref
        .read(settingsRepositoryProvider)
        .setString(lanPairingCodeSealedKey, sealField(code));
    return code;
  }

  Future<void> setReceiveRoot(String raw) async {
    final root = raw.trim();
    if (root.isEmpty) {
      throw const AppError(
        AppErrorCategory.config,
        code: 'lan.receiveRoot.empty',
        message: '接收目录不能为空',
      );
    }
    final current = await _current();
    final next = current.copyWith(receiveRoot: root);
    state = AsyncData(next);
    await ref
        .read(settingsRepositoryProvider)
        .setString(lanReceiveRootKey, root);
  }
}

final lanSettingsProvider =
    AsyncNotifierProvider<LanSettingsController, LanSettings>(
      LanSettingsController.new,
    );
