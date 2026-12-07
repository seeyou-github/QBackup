import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/features/profile/application/proxy_settings_controller.dart';

import '../../support/tmp_config.dart';

void main() {
  late ProviderContainer container;

  setUp(() async {
    await resetTmpConfig();
    container = ProviderContainer();
    addTearDown(container.dispose);
  });

  test('默认开启：没存过设置就走系统代理', () async {
    expect(await container.read(proxySettingsProvider.future), isTrue);
  });

  test('关掉后落盘，新容器读回关闭', () async {
    await container.read(proxySettingsProvider.future);
    await container.read(proxySettingsProvider.notifier).set(false);

    expect(
      await SettingsRepository(tmpJsonFile('settings'))
          .getString(ProxySettingsController.settingKey),
      'off',
    );

    final fresh = ProviderContainer();
    addTearDown(fresh.dispose);
    expect(await fresh.read(proxySettingsProvider.future), isFalse);
  });

  test('再打开会写回 on', () async {
    await container.read(proxySettingsProvider.future);
    await container.read(proxySettingsProvider.notifier).set(false);
    await container.read(proxySettingsProvider.notifier).set(true);

    expect(
      await SettingsRepository(tmpJsonFile('settings'))
          .getString(ProxySettingsController.settingKey),
      'on',
    );
    expect(container.read(proxySettingsProvider).value, isTrue);
  });
}
