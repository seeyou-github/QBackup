import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/exclude_repository.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';

void main() {
  late AppDatabase db;
  late ExcludeRepository repo;

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    repo = ExcludeRepository(db);
  });
  tearDown(() => db.close());

  test('空表读出空规则集', () async {
    expect((await repo.load()).isEmpty, isTrue);
  });

  test('整表保存后可读回', () async {
    const rules = ExcludeRuleSet(
      dirs: ['a/b', '*/cache'],
      files: ['*.log', r'/^IMG_\d+\.jpg$/'],
    );
    await repo.replaceAll(rules);

    final loaded = await repo.load();
    expect(loaded.toJson(), rules.toJson());
  });

  test('再次保存会覆盖旧规则', () async {
    await repo.replaceAll(const ExcludeRuleSet(dirs: ['old']));
    await repo.replaceAll(const ExcludeRuleSet(files: ['*.tmp']));

    final loaded = await repo.load();
    expect(loaded.dirs, isEmpty);
    expect(loaded.files, ['*.tmp']);
  });

  test('正则规则写入 is_regex 标记', () async {
    await repo.replaceAll(const ExcludeRuleSet(files: ['*.log', r'/^x$/']));
    final rows = await db.select(db.globalExcludeRows).get();
    final flags = {for (final row in rows) row.pattern: row.isRegex};
    expect(flags['*.log'], isFalse);
    expect(flags[r'/^x$/'], isTrue);
  });
}
