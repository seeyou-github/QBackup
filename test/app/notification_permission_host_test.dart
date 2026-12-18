import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbackup/app/notification_permission_host.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';
import 'package:qbackup/platform/notification_permission.dart';

import '../support/localization_delegates.dart';

class _FakeBridge extends NotificationPermissionBridge {
  _FakeBridge({required this.granted}) : super(isSupported: () => true);

  final bool granted;
  int openCalls = 0;

  @override
  Future<bool> hasPermission() async => granted;

  @override
  Future<void> openSettings() async {
    openCalls++;
  }
}

Future<void> _pumpHost(WidgetTester tester, _FakeBridge bridge) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: NotificationPermissionHost(
        bridge: bridge,
        child: const Scaffold(body: Text('home')),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('缺少通知权限时弹框，点「去设置」跳系统设置页', (tester) async {
    final bridge = _FakeBridge(granted: false);
    await _pumpHost(tester, bridge);

    expect(
      find.byKey(const Key('notification-permission-dialog')),
      findsOneWidget,
    );
    expect(find.text('通知权限未开启'), findsOneWidget);

    await tester.tap(
      find.byKey(const Key('notification-permission-open-settings')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('notification-permission-dialog')),
      findsNothing,
    );
    expect(bridge.openCalls, 1);
  });

  testWidgets('点「稍后」只关闭弹框，不跳设置', (tester) async {
    final bridge = _FakeBridge(granted: false);
    await _pumpHost(tester, bridge);

    await tester.tap(find.byKey(const Key('notification-permission-later')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('notification-permission-dialog')),
      findsNothing,
    );
    expect(bridge.openCalls, 0);
  });

  testWidgets('已有通知权限时不弹框', (tester) async {
    final bridge = _FakeBridge(granted: true);
    await _pumpHost(tester, bridge);

    expect(
      find.byKey(const Key('notification-permission-dialog')),
      findsNothing,
    );
    expect(bridge.openCalls, 0);
  });
}
