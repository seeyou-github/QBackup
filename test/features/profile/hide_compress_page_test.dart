import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbackup/features/profile/application/hide_compress_controller.dart';
import 'package:qbackup/features/profile/presentation/settings_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/localization_delegates.dart';
import '../../support/tmp_config.dart';

/// 设置页里「隐藏压缩页面」开关的可见性。
///
/// 单独成文件是为了让 [setUp] 能安全地切到内存配置：`testWidgets` 体内是
/// fake-async，等真实文件 IO 会永远不返回，把整个测试进程挂死。
void main() {
  setUp(() async {
    await resetTmpConfig();
    useMemoryConfig();
  });

  tearDown(() => compressRouteHidden.value = false);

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
    final container = ProviderContainer(
      overrides: [hideCompressAppliesProvider.overrideWithValue(true)],
    );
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
}
