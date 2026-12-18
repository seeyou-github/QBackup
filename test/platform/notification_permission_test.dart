import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/platform/notification_permission.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.qbackup/notifications');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'hasPermission') return false;
      return null;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('Android 上查询通知权限并打开系统设置页', () async {
    final bridge = NotificationPermissionBridge(isSupported: () => true);

    expect(await bridge.hasPermission(), isFalse);
    await bridge.openSettings();

    expect(calls.map((call) => call.method), ['hasPermission', 'openSettings']);
  });

  test('非 Android 平台视为已授权且不发调用', () async {
    final bridge = NotificationPermissionBridge(isSupported: () => false);

    expect(await bridge.hasPermission(), isTrue);
    await bridge.openSettings();

    expect(calls, isEmpty);
  });

  test('通道缺失时不抛异常且按已授权处理', () async {
    messenger.setMockMethodCallHandler(channel, null);
    final bridge = NotificationPermissionBridge(isSupported: () => true);

    expect(await bridge.hasPermission(), isTrue);
    await expectLater(bridge.openSettings(), completes);
  });
}
