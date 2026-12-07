import '../config/json_file_store.dart';

/// 应用设置：`AppData/config/settings.json` 的 `settings` 段，扁平 key-value。
///
/// 只做字符串编解码，键语义由调用方定义。设置量很小（几十条），
/// 整份读进内存、改完原子写回即可。
class SettingsRepository {
  SettingsRepository(this._file);

  final JsonFileStore _file;

  /// 取一个字符串设置；键不存在、或值不是字符串（用户手工改了配置文件）
  /// 都按「没设过」处理，不当成错误冒到界面上。
  Future<String?> getString(String key) async {
    final value = (await _file.read())[key];
    return value is String ? value : null;
  }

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
