import 'package:drift/drift.dart' show OrderingTerm, Value;

import '../../domain/rules/rule_codec.dart';
import '../db/app_database.dart';

/// 全局排除规则仓储：行级存储（kind + pattern），对外按规则集合读写。
class ExcludeRepository {
  ExcludeRepository(this._db);

  final AppDatabase _db;

  Future<ExcludeRuleSet> load() async {
    final rows = await (_db.select(
      _db.globalExcludeRows,
    )..orderBy([(row) => OrderingTerm.asc(row.createdAt)])).get();
    final dirs = <String>[];
    final files = <String>[];
    for (final row in rows) {
      (row.kind == 'dir' ? dirs : files).add(row.pattern);
    }
    return ExcludeRuleSet(dirs: dirs, files: files);
  }

  /// 设置页整表保存：单事务内清空并重写。
  Future<void> replaceAll(ExcludeRuleSet rules) async {
    await _db.transaction(() async {
      await _db.delete(_db.globalExcludeRows).go();
      final base = DateTime.now().microsecondsSinceEpoch;
      var index = 0;
      for (final dir in rules.dirs) {
        await _insert('dir', dir, base + index++);
      }
      for (final file in rules.files) {
        await _insert('file', file, base + index++);
      }
    });
  }

  Future<void> _insert(String kind, String pattern, int createdAt) => _db
      .into(_db.globalExcludeRows)
      .insert(
        GlobalExcludeRowsCompanion(
          id: Value('${kind}_$createdAt'),
          kind: Value(kind),
          pattern: Value(pattern),
          isRegex: Value(ExcludeRuleCodec.regexBodyOf(pattern) != null),
          createdAt: Value(createdAt),
        ),
      );
}
