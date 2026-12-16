import '../../domain/models/remote.dart';
import '../config/json_file_store.dart';

/// 远端设备：`AppData/config/settings.json` 的顶层 `remotes` 列表。
///
/// 结构 `"remotes": [ ... ]`。口令以密文形式就在配置里
/// （见 `WebDavRemoteConfig.passwordSealed`），不再有独立的凭据文件——
/// 整个 config 目录拷走就能换机器。
///
/// 传入的是**整份文件视图**（`configStoreProvider`），不是 `section('remotes')`：
/// 段视图只适用于对象形态的段，套在列表上会多出一层 `remotes.remotes`。
class RemoteRepository {
  RemoteRepository(this._file);

  final JsonFileStore _file;

  /// 按配置里保存的顺序返回（「远端设备配置」页拖动排序后的顺序），
  /// 不再按名称重排；各页面的设备下拉也沿用这一顺序。
  Future<List<RemoteConfig>> list() async {
    final data = await _file.read();
    return JsonFileStore.objectsOf(data, 'remotes', RemoteConfig.fromJson);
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
    data['remotes'] = [for (final item in remotes) item.toJson()];
  });

  Future<void> delete(String id) => _file.update((data) {
    final remotes = JsonFileStore.objectsOf(
      data,
      'remotes',
      RemoteConfig.fromJson,
    )..removeWhere((item) => item.id == id);
    data['remotes'] = [for (final item in remotes) item.toJson()];
  });

  /// 按 [orderedIds] 重排设备并写回配置；未列出的设备按原相对顺序补在末尾。
  Future<void> reorder(List<String> orderedIds) => _file.update((data) {
    final remotes = JsonFileStore.objectsOf(
      data,
      'remotes',
      RemoteConfig.fromJson,
    );
    final byId = {for (final remote in remotes) remote.id: remote};
    final ordered = <RemoteConfig>[];
    final seen = <String>{};
    for (final id in orderedIds) {
      final remote = byId[id];
      if (remote != null && seen.add(id)) ordered.add(remote);
    }
    for (final remote in remotes) {
      if (seen.add(remote.id)) ordered.add(remote);
    }
    data['remotes'] = [for (final remote in ordered) remote.toJson()];
  });
}
