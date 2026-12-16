import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/platform/lan_foreground_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.qbackup/lan_service');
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

  test('start/stop 通过通道下发，重复调用不重复下发', () async {
    final service = LanForegroundService(
      channel: channel,
      isSupported: () => true,
    );

    await service.start();
    await service.start();
    expect(service.isStarted, isTrue);
    await service.stop();
    await service.stop();
    expect(service.isStarted, isFalse);

    expect(calls.map((call) => call.method), ['start', 'stop']);
  });

  test('未支持平台不发送调用', () async {
    final service = LanForegroundService(
      channel: channel,
      isSupported: () => false,
    );

    await service.start();
    await service.stop();

    expect(calls, isEmpty);
    expect(service.isStarted, isFalse);
  });

  test('未 start 时 stop 不发送调用', () async {
    final service = LanForegroundService(
      channel: channel,
      isSupported: () => true,
    );

    await service.stop();

    expect(calls, isEmpty);
  });

  test('原生通道异常被吞掉，不影响局域网运行', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      throw PlatformException(code: 'busy');
    });
    final service = LanForegroundService(
      channel: channel,
      isSupported: () => true,
    );

    await service.start();
    expect(service.isStarted, isTrue);
    await service.stop();
    expect(service.isStarted, isFalse);

    expect(calls.map((call) => call.method), ['start', 'stop']);
  });
}
