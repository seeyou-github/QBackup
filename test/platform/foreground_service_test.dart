import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/platform/foreground_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.qbackup/foreground');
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

  test('start/update/stop 通过通道下发', () async {
    final service = ForegroundService(
      channel: channel,
      isSupported: () => true,
    );

    await service.start(taskName: '照片备份');
    await service.update(done: 2, total: 4);
    await service.stop();

    expect(calls.map((call) => call.method), ['start', 'update', 'stop']);
    expect(calls.first.arguments, {'taskName': '照片备份'});
    expect(calls[1].arguments, {'done': 2, 'total': 4});
  });

  test('未支持平台不发送调用', () async {
    final service = ForegroundService(
      channel: channel,
      isSupported: () => false,
    );

    await service.start(taskName: 'x');
    await service.update(done: 1, total: 2);
    await service.stop();

    expect(calls, isEmpty);
  });

  test('未 start 时 update/stop 不发送', () async {
    final service = ForegroundService(
      channel: channel,
      isSupported: () => true,
    );

    await service.update(done: 1, total: 2);
    await service.stop();

    expect(calls, isEmpty);
  });
}
