import '../../domain/backup/scheduler.dart';
import '../repos/settings_repository.dart';

/// 自动备份状态的持久化：落在 Settings 表，随配置一起被备份/还原。
class SettingsAutoBackupStateStore implements AutoBackupStateStore {
  SettingsAutoBackupStateStore(this._settings);

  final SettingsRepository _settings;

  static const lastAtKey = 'backup.state.lastAt';
  static const digestKey = 'backup.state.digest';

  @override
  Future<AutoBackupState> load() async {
    final all = await _settings.readAll();
    final lastAt = DateTime.tryParse(all[lastAtKey] ?? '')?.toUtc();
    final digest = all[digestKey];
    return AutoBackupState(
      lastUploadedAt: lastAt,
      digest: (digest ?? '').isEmpty ? null : digest,
    );
  }

  @override
  Future<void> save(AutoBackupState state) async {
    final lastAt = state.lastUploadedAt;
    if (lastAt == null) {
      await _settings.remove(lastAtKey);
    } else {
      await _settings.setString(lastAtKey, lastAt.toUtc().toIso8601String());
    }
    final digest = state.digest;
    if (digest == null) {
      await _settings.remove(digestKey);
    } else {
      await _settings.setString(digestKey, digest);
    }
  }
}
