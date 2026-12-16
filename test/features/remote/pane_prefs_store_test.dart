import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/features/remote/application/pane_prefs_store.dart';

import '../../support/tmp_config.dart';

void main() {
  late RemotePanePrefs prefs;

  setUp(() async {
    await resetTmpConfig();
    prefs = RemotePanePrefs(SettingsRepository(tmpSettings()));
  });

  test('记住并读回最后远端设备与路径', () async {
    expect((await prefs.loadRemote()).remoteId, isNull);

    await prefs.saveRemote(remoteId: 'r1', path: 'Photos/2026');

    expect(await prefs.loadRemote(), (remoteId: 'r1', path: 'Photos/2026'));
  });

  test('记住本地路径；空白值不覆盖已有记录', () async {
    expect(await prefs.loadLocalPath(), isNull);

    await prefs.saveLocalPath('D:/Download/Test');
    expect(await prefs.loadLocalPath(), 'D:/Download/Test');

    await prefs.saveLocalPath('   ');
    expect(await prefs.loadLocalPath(), 'D:/Download/Test');
  });
}
