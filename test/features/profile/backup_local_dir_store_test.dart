import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/features/profile/backup_restore/application/backup_local_dir_store.dart';

import '../../support/tmp_config.dart';

void main() {
  late BackupLocalDirStore store;

  setUp(() async {
    await resetTmpConfig();
    store = BackupLocalDirStore(SettingsRepository(tmpSettings()));
  });

  test('没选过目录时返回 null', () async {
    expect(await store.last(), isNull);
  });

  test('从选中的文件路径记住所在目录并读回', () async {
    await store.rememberFromFile('D:/BackupDir/Backup_windows_2026-12-15.zip');

    expect(await store.last(), 'D:/BackupDir');
    expect(
      await SettingsRepository(tmpSettings())
          .getString(BackupLocalDirStore.settingKey),
      'D:/BackupDir',
    );
  });

  test('再次选择会覆盖旧目录', () async {
    await store.remember('D:/old');
    await store.rememberFromFile('E:/new/backup.zip');

    expect(await store.last(), 'E:/new');
  });

  test('Android content:// URI 与空白值不写入', () async {
    await store.remember('D:/keep');
    await store.rememberFromFile(
      'content://com.android.externalstorage.documents/document/'
      'primary%3ADownload%2Fbackup.zip',
    );
    await store.remember('   ');

    expect(await store.last(), 'D:/keep');
  });
}
