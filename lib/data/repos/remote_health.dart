import '../repos/settings_repository.dart';

/// 远端「最近可用」标记（设计文档 §6.4：连接测试成功即记录）。
class RemoteHealth {
  RemoteHealth(this._settings);

  static const _prefix = 'remote.lastSeen.';

  final SettingsRepository _settings;

  static String key(String remoteId) => '$_prefix$remoteId';

  Future<DateTime?> lastSeen(String remoteId) async {
    final value = await _settings.getString(key(remoteId));
    return value == null ? null : DateTime.tryParse(value);
  }

  Future<void> markAvailable(String remoteId, DateTime at) =>
      _settings.setString(key(remoteId), at.toUtc().toIso8601String());

  Future<void> clear(String remoteId) => _settings.remove(key(remoteId));
}
