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

  test('consumeOpenTasks 把原生标记读回来', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'consumeOpenTasks';
    });
    final service = ForegroundService(
      channel: channel,
      isSupported: () => true,
    );

    expect(await service.consumeOpenTasks(), isTrue);
    expect(calls.single.method, 'consumeOpenTasks');
  });

  test('consumeOpenTasks 在未支持平台直接返回 false', () async {
    final service = ForegroundService(
      channel: channel,
      isSupported: () => false,
    );

    expect(await service.consumeOpenTasks(), isFalse);
    expect(calls, isEmpty);
  });

  test('原生下发 openTasks 时触发回调', () async {
    final service = ForegroundService(
      channel: channel,
      isSupported: () => true,
    );
    var opened = 0;
    service.onOpenTasks(() => opened++);
    await service.start(taskName: '照片备份');

    // 模拟原生主动调用 Dart。
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('openTasks'),
      ),
      (_) {},
    );

    expect(opened, 1);
  });

  test('未支持平台不注册 openTasks 回调', () async {
    final service = ForegroundService(
      channel: channel,
      isSupported: () => false,
    );
    var opened = 0;
    service.onOpenTasks(() => opened++);
    await service.start(taskName: 'x');

    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('openTasks'),
      ),
      (_) {},
    );

    expect(opened, 0);
  });
}
