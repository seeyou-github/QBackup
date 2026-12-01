import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/settings_repository.dart';

void main() {
  late AppDatabase db;
  late SettingsRepository repo;

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    repo = SettingsRepository(db);
  });
  tearDown(() => db.close());

  test('读取不存在的键返回 null', () async {
    expect(await repo.getString('theme'), isNull);
  });

  test('写入、覆盖与批量读取', () async {
    await repo.setString('theme', 'dark');
    await repo.setString('maxConcurrency', '4');
    await repo.setString('theme', 'light');

    expect(await repo.getString('theme'), 'light');
    expect(await repo.readAll(), {'theme': 'light', 'maxConcurrency': '4'});
  });

  test('删除键', () async {
    await repo.setString('theme', 'dark');
    await repo.remove('theme');
    expect(await repo.getString('theme'), isNull);
  });
}
