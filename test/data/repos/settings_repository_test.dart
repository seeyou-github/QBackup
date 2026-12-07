import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/repos/settings_repository.dart';

import '../../support/tmp_config.dart';

void main() {
  late SettingsRepository repo;

  setUp(() async {
    await resetTmpConfig();
    repo = SettingsRepository(tmpJsonFile('settings'));
  });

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
