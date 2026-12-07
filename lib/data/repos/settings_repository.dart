import '../config/json_file_store.dart';

/// 应用设置：`AppData/config/settings.json` 的 `settings` 段，扁平 key-value。
///
/// 只做字符串编解码，键语义由调用方定义。设置量很小（几十条），
/// 整份读进内存、改完原子写回即可。
class SettingsRepository {
  SettingsRepository(this._file);

  final JsonFileStore _file;

  Future<String?> getString(String key) async =>
      (await _file.read())[key] as String?;

  Future<void> setString(String key, String value) =>
      _file.update((data) => data[key] = value);

  Future<void> remove(String key) => _file.update((data) => data.remove(key));

  Future<Map<String, String>> readAll() async {
    final data = await _file.read();
    return {
      for (final entry in data.entries)
        if (entry.value is String) entry.key: entry.value! as String,
    };
  }
}
