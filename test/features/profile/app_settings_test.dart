import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbackup/core/logging/app_logger.dart';
import 'package:qbackup/core/theme/theme_mode_provider.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/domain/models/sync_trash.dart';
import 'package:qbackup/domain/models/transfer_settings.dart';
import 'package:qbackup/features/profile/application/keep_deleted_controller.dart';
import 'package:qbackup/features/profile/application/log_settings_controller.dart';
import 'package:qbackup/features/profile/application/transfer_settings_controller.dart';

import '../../support/tmp_config.dart';

void main() {
  late ProviderContainer container;

  setUp(() async {
    await resetTmpConfig();
    container = ProviderContainer();
    addTearDown(container.dispose);
  });

  group('主题', () {
    test('默认跟随系统', () async {
      expect(await container.read(themeModeProvider.future), ThemeMode.system);
    });

    test('设置后持久化并在新容器读回', () async {
      await container.read(themeModeProvider.future);
      await container.read(themeModeProvider.notifier).set(ThemeMode.dark);

      expect(
        await SettingsRepository(tmpSettings()).getString(themeModeSettingKey),
        'dark',
      );

      final fresh = ProviderContainer();
      addTearDown(fresh.dispose);
      expect(await fresh.read(themeModeProvider.future), ThemeMode.dark);
    });

    test('坏值退回跟随系统', () async {
      await SettingsRepository(tmpSettings())
          .setString(themeModeSettingKey, 'neon');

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
        await SettingsRepository(tmpSettings()).getString(logEnabledSettingKey),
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
      expect(
        await SettingsRepository(tmpSettings()).getString(segmentSizeKey),
        '0',
      );
    });
  });

  group('同步不删除文件', () {
    test('默认开启', () async {
      expect(await container.read(keepDeletedProvider.future), isTrue);
      expect(container.read(keepDeletedEnabledProvider), isTrue);
    });

    test('关掉后落盘 false，新容器读回关闭', () async {
      await container.read(keepDeletedProvider.future);
      await container.read(keepDeletedProvider.notifier).set(false);

      expect(
        await SettingsRepository(tmpSettings()).getString(SyncTrash.settingKey),
        'false',
      );

      final fresh = ProviderContainer();
      addTearDown(fresh.dispose);
      expect(await fresh.read(keepDeletedProvider.future), isFalse);
      expect(fresh.read(keepDeletedEnabledProvider), isFalse);
    });

    test('坏值按默认（开）处理：读不出来也不能变成真删', () async {
      await SettingsRepository(tmpSettings())
          .setString(SyncTrash.settingKey, 'maybe');

      final fresh = ProviderContainer();
      addTearDown(fresh.dispose);
      expect(await fresh.read(keepDeletedProvider.future), isTrue);
    });
  });
}
