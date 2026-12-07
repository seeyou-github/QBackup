import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/features/remote/application/download_dir_store.dart';

import '../../support/tmp_config.dart';

void main() {
  late DownloadDirStore store;

  setUp(() async {
    await resetTmpConfig();
    store = DownloadDirStore(SettingsRepository(tmpJsonFile('settings')));
  });

  test('没选过目录时返回 null', () async {
    expect(await store.last(), isNull);
  });

  test('记住上次选的目录并读回', () async {
    await store.remember('D:/Downloads/QBackup');

    expect(await store.last(), 'D:/Downloads/QBackup');
    expect(
      await SettingsRepository(tmpJsonFile('settings'))
          .getString(DownloadDirStore.settingKey),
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
