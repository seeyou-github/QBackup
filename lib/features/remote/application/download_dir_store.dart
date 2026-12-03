import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../data/repos/settings_repository.dart';

/// 「远端 → 下载」上次选过的本地目录。
///
/// 系统目录选择框每次都会从默认位置打开，用户明明一直在往同一个盘放东西，
/// 却要每回都点进去一次。这里把选过的目录记在 Settings 表里，下次直接定位过去。
class DownloadDirStore {
  DownloadDirStore(this._settings);

  final SettingsRepository _settings;

  static const settingKey = 'remote.download.dir';

  /// 上次选的目录；没选过（或读失败）返回 null。
  Future<String?> last() async {
    try {
      final value = (await _settings.getString(settingKey) ?? '').trim();
      return value.isEmpty ? null : value;
    } on Object {
      return null;
    }
  }

  /// 记住本次选的目录；空值忽略，写失败不影响下载本身。
  Future<void> remember(String path) async {
    final value = path.trim();
    if (value.isEmpty) return;
    try {
      await _settings.setString(settingKey, value);
    } on Object {
      // 记不住最多下次重新选一遍，不值得打断下载。
    }
  }
}

final downloadDirStoreProvider = Provider<DownloadDirStore>(
  (ref) => DownloadDirStore(ref.watch(settingsRepositoryProvider)),
);
