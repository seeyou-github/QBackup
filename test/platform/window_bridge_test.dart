import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/platform/window_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.qbackup/window');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('Windows 上 ready 会通知 runner 显示窗口', () async {
    final bridge = WindowBridge(channel: channel, isSupported: () => true);

    await bridge.ready();

    expect(calls.map((call) => call.method), ['ready']);
  });

  test('其它平台不发调用', () async {
    final bridge = WindowBridge(channel: channel, isSupported: () => false);

    await bridge.ready();

    expect(calls, isEmpty);
  });

  test('通道缺失（老 runner）不抛异常', () async {
    messenger.setMockMethodCallHandler(channel, null);
    final bridge = WindowBridge(channel: channel, isSupported: () => true);

    await expectLater(bridge.ready(), completes);
  });
}
