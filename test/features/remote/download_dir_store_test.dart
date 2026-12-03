import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/features/remote/application/download_dir_store.dart';

void main() {
  late AppDatabase db;
  late DownloadDirStore store;

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    store = DownloadDirStore(SettingsRepository(db));
  });

  tearDown(() => db.close());

  test('没选过目录时返回 null', () async {
    expect(await store.last(), isNull);
  });

  test('记住上次选的目录并读回', () async {
    await store.remember('D:/Downloads/QBackup');

    expect(await store.last(), 'D:/Downloads/QBackup');
    expect(
      await SettingsRepository(db).getString(DownloadDirStore.settingKey),
      'D:/Downloads/QBackup',
    );
  });

  test('再次选择会覆盖旧值', () async {
    await store.remember('D:/old');
    await store.remember('E:/new');

    expect(await store.last(), 'E:/new');
  });

  test('空白值不写入，避免把已有记录抹成空串', () async {
    await store.remember('D:/keep');
    await store.remember('   ');

    expect(await store.last(), 'D:/keep');
  });
}
