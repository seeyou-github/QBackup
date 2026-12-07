import '../../domain/rules/rule_codec.dart';
import '../config/json_file_store.dart';

/// 全局排除规则：`AppData/config/excludes.json`。
///
/// 结构 `{"version": 1, "dirs": [...], "files": [...]}`，与
/// `ExcludeRuleSet.toJson()` 同形，用户可以直接打开文件批量改规则。
class ExcludeRepository {
  ExcludeRepository(this._file);

  final JsonFileStore _file;

  Future<ExcludeRuleSet> load() async {
    final data = await _file.read();
    return ExcludeRuleSet(
      dirs: [
        for (final item in JsonFileStore.listOf(data, 'dirs'))
          if (item is String) item,
      ],
      files: [
        for (final item in JsonFileStore.listOf(data, 'files'))
          if (item is String) item,
      ],
    );
  }

  /// 设置页整表保存：一次性替换两份列表。
  Future<void> replaceAll(ExcludeRuleSet rules) => _file.update((data) {
    data['version'] = 1;
    data['dirs'] = List<String>.of(rules.dirs);
    data['files'] = List<String>.of(rules.files);
  });
}
