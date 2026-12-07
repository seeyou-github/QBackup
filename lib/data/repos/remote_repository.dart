import '../../domain/models/remote.dart';
import '../config/json_file_store.dart';

/// 远端设备：`AppData/config/remotes.json`。
///
/// 结构 `{"version": 1, "remotes": [ ... ]}`。口令以密文形式就在配置里
/// （见 `WebDavRemoteConfig.passwordSealed`），不再有独立的凭据文件——
/// 整个 config 目录拷走就能换机器。
class RemoteRepository {
  RemoteRepository(this._file);

  final JsonFileStore _file;

  Future<List<RemoteConfig>> list() async {
    final data = await _file.read();
    final remotes = JsonFileStore.objectsOf(
      data,
      'remotes',
      RemoteConfig.fromJson,
    );
    return remotes..sort((a, b) => a.name.compareTo(b.name));
  }

  Future<RemoteConfig?> findById(String id) async {
    for (final remote in await list()) {
      if (remote.id == id) return remote;
    }
    return null;
  }

  Future<void> save(RemoteConfig remote) => _file.update((data) {
    final remotes = JsonFileStore.objectsOf(
      data,
      'remotes',
      RemoteConfig.fromJson,
    );
    final index = remotes.indexWhere((item) => item.id == remote.id);
    if (index >= 0) {
      remotes[index] = remote;
    } else {
      remotes.add(remote);
    }
    data['version'] = 1;
    data['remotes'] = [for (final item in remotes) item.toJson()];
  });

  Future<void> delete(String id) => _file.update((data) {
    final remotes = JsonFileStore.objectsOf(
      data,
      'remotes',
      RemoteConfig.fromJson,
    )..removeWhere((item) => item.id == id);
    data['version'] = 1;
    data['remotes'] = [for (final item in remotes) item.toJson()];
  });
}
