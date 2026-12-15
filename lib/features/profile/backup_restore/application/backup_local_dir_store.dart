import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../app/providers.dart';
import '../../../../data/repos/settings_repository.dart';

/// 备份包「一键导出 / 一键导入」上次选中的目录。
///
/// Windows 上系统文件对话框每次都会回到默认位置，用户一直往同一个目录备份
/// 却要每次重新点进去；这里把上次选中的文件所在目录记在 Settings 表里，
/// 下次打开保存/打开对话框时直接定位过去。
class BackupLocalDirStore {
  BackupLocalDirStore(this._settings);

  final SettingsRepository _settings;

  static const settingKey = 'backup.local.dir';

  /// 上次选的目录；没选过（或读失败）返回 null。
  Future<String?> last() async {
    try {
      final value = (await _settings.getString(settingKey) ?? '').trim();
      return value.isEmpty ? null : value;
    } on Object {
      return null;
    }
  }

  /// 记住目录；空值忽略，写失败不影响导入导出本身。
  Future<void> remember(String directory) async {
    final value = directory.trim();
    if (value.isEmpty) return;
    try {
      await _settings.setString(settingKey, value);
    } on Object {
      // 记不住最多下次重新选一遍，不值得打断导入导出。
    }
  }

  /// 从用户选中的文件路径提取所在目录并记住。
  ///
  /// Android SAF 返回 `content://` URI，不是本机目录，直接忽略。
  Future<void> rememberFromFile(String filePath) async {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty || trimmed.startsWith('content://')) return;
    final directory = p.dirname(trimmed);
    if (directory.isEmpty || directory == '.' || directory == trimmed) return;
    await remember(directory);
  }
}

final backupLocalDirStoreProvider = Provider<BackupLocalDirStore>(
  (ref) => BackupLocalDirStore(ref.watch(settingsRepositoryProvider)),
);
