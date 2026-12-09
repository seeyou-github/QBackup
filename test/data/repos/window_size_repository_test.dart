import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/data/repos/window_size_repository.dart';
import 'package:qbackup/domain/models/window_size.dart';

import '../../support/tmp_config.dart';

void main() {
  late WindowSizeRepository windowSize;

  setUp(() async {
    await resetTmpConfig();
    windowSize = WindowSizeRepository(tmpConfigStore());
  });

  test('读写顶层 window 段，设置段原样保留', () async {
    final settings = SettingsRepository(tmpSettings());
    await settings.setString('theme', 'dark');

    await windowSize.save(const WindowSize(width: 1600, height: 900));

    expect(await windowSize.load(), const WindowSize(width: 1600, height: 900));
    expect(await settings.getString('theme'), 'dark');
  });

  test('clear 后当作没有记录', () async {
    await windowSize.save(const WindowSize(width: 1600, height: 900));

    await windowSize.clear();

    expect(await windowSize.load(), isNull);
  });

  test('尺寸不在合理区间时按没有记录处理', () async {
    await tmpConfigStore().update((data) {
      data['window'] = {'width': 100, 'height': 900};
    });

    expect(await windowSize.load(), isNull);
  });

  test('字段类型不对时按没有记录处理', () async {
    await tmpConfigStore().update((data) {
      data['window'] = {'width': '1600', 'height': 900};
    });

    expect(await windowSize.load(), isNull);
  });
}
