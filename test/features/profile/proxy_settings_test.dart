import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/features/profile/application/proxy_settings_controller.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
  });

  tearDown(() => db.close());

  test('默认开启：没存过设置就走系统代理', () async {
    expect(await container.read(proxySettingsProvider.future), isTrue);
  });

  test('关掉后落盘，新容器读回关闭', () async {
    await container.read(proxySettingsProvider.future);
    await container.read(proxySettingsProvider.notifier).set(false);

    expect(
      await SettingsRepository(db)
          .getString(ProxySettingsController.settingKey),
      'off',
    );

    final fresh = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(fresh.dispose);
    expect(await fresh.read(proxySettingsProvider.future), isFalse);
  });

  test('再打开会写回 on', () async {
    await container.read(proxySettingsProvider.future);
    await container.read(proxySettingsProvider.notifier).set(false);
    await container.read(proxySettingsProvider.notifier).set(true);

    expect(
      await SettingsRepository(db)
          .getString(ProxySettingsController.settingKey),
      'on',
    );
    expect(container.read(proxySettingsProvider).value, isTrue);
  });
}
