import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/core/logging/app_logger.dart';
import 'package:qbackup/core/theme/theme_mode_provider.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/domain/models/transfer_settings.dart';
import 'package:qbackup/features/profile/application/log_settings_controller.dart';
import 'package:qbackup/features/profile/application/transfer_settings_controller.dart';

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

  group('日志开关', () {
    test('默认关闭，打开后持久化并同步到日志器', () async {
      expect(await container.read(logEnabledProvider.future), isFalse);

      await container.read(logEnabledProvider.notifier).set(true);
      expect(AppLogger.instance.enabled, isTrue);
      expect(
        await SettingsRepository(db).getString(logEnabledSettingKey),
        'true',
      );

      await container.read(logEnabledProvider.notifier).set(false);
      expect(AppLogger.instance.enabled, isFalse);
    });
  });

  group('传输设置', () {
    test('默认不分段；切到分段再切回，0 能正确落库并读回', () async {
      final initial = await container.read(transferSettingsProvider.future);
      expect(initial.segmentSizeBytes, TransferSettings.segmentSizeOff);

      await container
          .read(transferSettingsProvider.notifier)
          .apply((value) => value.copyWith(segmentSizeBytes: 2 * 1024 * 1024));
      final enabled = await container.read(transferSettingsProvider.future);
      expect(enabled.segmentEnabled, isTrue);

      await container
          .read(transferSettingsProvider.notifier)
          .apply((value) => value.copyWith(segmentSizeBytes: 0));
      final off = await container.read(transferSettingsProvider.future);
      expect(off.segmentSizeBytes, 0);
      expect(off.segmentEnabled, isFalse);
      expect(await SettingsRepository(db).getString(segmentSizeKey), '0');
    });
  });
}
