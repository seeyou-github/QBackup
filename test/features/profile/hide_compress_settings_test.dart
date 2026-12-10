import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/features/profile/application/hide_compress_controller.dart';
import 'package:qbackup/features/profile/presentation/settings_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/localization_delegates.dart';
import '../../support/tmp_config.dart';

void main() {
  late ProviderContainer container;

  /// Android 语义的容器：开关生效。
  ProviderContainer androidContainer() => ProviderContainer(
    overrides: [hideCompressAppliesProvider.overrideWithValue(true)],
  );

  setUp(() async {
    await resetTmpConfig();
    compressRouteHidden.value = false;
    container = androidContainer();
    addTearDown(container.dispose);
    addTearDown(() => compressRouteHidden.value = false);
  });

  test('默认开启：没存过设置就隐藏压缩页', () async {
    expect(await container.read(hideCompressProvider.future), isTrue);
    expect(container.read(compressPageHiddenProvider), isTrue);
    // 路由器靠这个同步值改道，必须一并落地。
    expect(compressRouteHidden.value, isTrue);
  });

  test('关掉后落盘 false，新容器读回「显示」', () async {
    await container.read(hideCompressProvider.future);
    await container.read(hideCompressProvider.notifier).set(false);

    expect(
      await SettingsRepository(tmpSettings()).getString(hideCompressSettingKey),
      'false',
    );
    expect(compressRouteHidden.value, isFalse);

    final fresh = androidContainer();
    addTearDown(fresh.dispose);
    expect(await fresh.read(hideCompressProvider.future), isFalse);
    expect(fresh.read(compressPageHiddenProvider), isFalse);
  });

  test('坏值按默认（隐藏）处理', () async {
    await SettingsRepository(tmpSettings())
        .setString(hideCompressSettingKey, 'maybe');

    expect(await container.read(hideCompressProvider.future), isTrue);
  });

  test('桌面平台恒不隐藏，即便配置文件写着 true', () async {
    await SettingsRepository(tmpSettings())
        .setString(hideCompressSettingKey, 'true');

    // 不 override：按真实平台判定。测试机是桌面，开关不生效。
    final desktop = ProviderContainer();
    addTearDown(desktop.dispose);
    expect(await desktop.read(hideCompressProvider.future), isFalse);
    expect(desktop.read(compressPageHiddenProvider), isFalse);
    expect(compressRouteHidden.value, isFalse);
  });

  test('桌面平台调用 set 不改运行时状态', () async {
    final desktop = ProviderContainer();
    addTearDown(desktop.dispose);
    await desktop.read(hideCompressProvider.future);

    await desktop.read(hideCompressProvider.notifier).set(true);

    expect(desktop.read(compressPageHiddenProvider), isFalse);
    expect(compressRouteHidden.value, isFalse);
  });

  group('设置页', () {
    Widget page(ProviderContainer container) => UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SettingsPage(),
      ),
    );

    testWidgets('Android 上出现开关，且默认是开启状态', (tester) async {
      await resetTmpConfig();
      useMemoryConfig();
      addTearDown(() => compressRouteHidden.value = false);

      final container = androidContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(page(container));
      await tester.pumpAndSettle();

      final toggle = find.byKey(const Key('settings-hide-compress-toggle'));
      expect(toggle, findsOneWidget);
      expect(find.text('隐藏压缩页面'), findsOneWidget);
      // 缺省即开启：装好新版先看到四类导航。
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    });

    testWidgets('桌面端不显示这个开关（改了也不会有反应，不如不摆）', (tester) async {
      await resetTmpConfig();
      useMemoryConfig();
      addTearDown(() => compressRouteHidden.value = false);

      // 不 override：测试机是桌面平台，开关不生效。
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(page(container));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('settings-hide-compress-toggle')),
        findsNothing,
      );
      expect(find.text('隐藏压缩页面'), findsNothing);
    });
  });
}
