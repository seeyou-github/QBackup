import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../data/repos/settings_repository.dart';

/// 远端页桌面双栏记住的「上次设备与路径」：`settings` 段 3 个键。
///
/// 左侧远端设备 + 远端路径、右侧本地路径。移动端单栏不读写这些键，
/// 双方互不影响。
class RemotePanePrefs {
  RemotePanePrefs(this._settings);

  final SettingsRepository _settings;

  static const remoteIdKey = 'remote.pane.remoteId';
  static const remotePathKey = 'remote.pane.remotePath';
  static const localPathKey = 'remote.pane.localPath';

  Future<({String? remoteId, String path})> loadRemote() async {
    try {
      final values = await _settings.readAll();
      final id = (values[remoteIdKey] ?? '').trim();
      final path = (values[remotePathKey] ?? '').trim();
      return (remoteId: id.isEmpty ? null : id, path: path);
    } on Object {
      return (remoteId: null, path: '');
    }
  }

  Future<void> saveRemote({
    required String remoteId,
    required String path,
  }) async {
    try {
      await _settings.setString(remoteIdKey, remoteId.trim());
      await _settings.setString(remotePathKey, path.trim());
    } on Object {
      // 记不住只影响下次打开时的默认位置，不打断浏览。
    }
  }

  Future<String?> loadLocalPath() async {
    try {
      final value = (await _settings.getString(localPathKey) ?? '').trim();
      return value.isEmpty ? null : value;
    } on Object {
      return null;
    }
  }

  Future<void> saveLocalPath(String path) async {
    final value = path.trim();
    if (value.isEmpty) return;
    try {
      await _settings.setString(localPathKey, value);
    } on Object {
      // 同上，允许记忆失败。
    }
  }
}

final remotePanePrefsProvider = Provider<RemotePanePrefs>(
  (ref) => RemotePanePrefs(ref.watch(settingsRepositoryProvider)),
);
