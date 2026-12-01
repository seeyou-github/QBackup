import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/core/theme/theme_mode_provider.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/features/profile/application/default_concurrency_controller.dart';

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

  group('主题', () {
    test('默认跟随系统', () async {
      expect(await container.read(themeModeProvider.future), ThemeMode.system);
    });

    test('设置后持久化并在新容器读回', () async {
      await container.read(themeModeProvider.future);
      await container.read(themeModeProvider.notifier).set(ThemeMode.dark);

      expect(
        await SettingsRepository(db).getString(themeModeSettingKey),
        'dark',
      );

      final fresh = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );
      addTearDown(fresh.dispose);
      expect(await fresh.read(themeModeProvider.future), ThemeMode.dark);
    });

    test('坏值退回跟随系统', () async {
      await SettingsRepository(db).setString(themeModeSettingKey, 'neon');

      expect(await container.read(themeModeProvider.future), ThemeMode.system);
    });

    test('parseThemeMode', () {
      expect(parseThemeMode('light'), ThemeMode.light);
      expect(parseThemeMode('dark'), ThemeMode.dark);
      expect(parseThemeMode(null), ThemeMode.system);
      expect(parseThemeMode('DARK'), ThemeMode.system);
    });
  });

  group('默认并发', () {
    test('默认等于领域默认值', () async {
      expect(
        await container.read(defaultConcurrencyProvider.future),
        const Concurrency().upload,
      );
    });

    test('设置后持久化并夹到合法区间', () async {
      await container.read(defaultConcurrencyProvider.notifier).set(8);

      expect(
        await SettingsRepository(db).getString(defaultConcurrencySettingKey),
        '8',
      );
      expect(container.read(defaultConcurrencyProvider).value, 8);

      await container.read(defaultConcurrencyProvider.notifier).set(99);
      expect(container.read(defaultConcurrencyProvider).value, Concurrency.max);
    });

    test('非法值退回默认', () {
      expect(parseDefaultConcurrency(null), const Concurrency().upload);
      expect(parseDefaultConcurrency('abc'), const Concurrency().upload);
      expect(parseDefaultConcurrency('0'), Concurrency.min);
      expect(parseDefaultConcurrency('100'), Concurrency.max);
    });

    test('读设置抛错时退回默认', () async {
      await db.close();

      expect(
        await container.read(defaultConcurrencyProvider.future),
        const Concurrency().upload,
      );
      db = AppDatabase(executor: NativeDatabase.memory());
    });
  });
}
