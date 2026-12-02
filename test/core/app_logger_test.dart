import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/logging/app_logger.dart';
import 'package:qbackup/core/logging/log_rotation.dart';

void main() {
  group('LogRotationPolicy', () {
    test('达到 5MB 阈值才轮转', () {
      const policy = LogRotationPolicy();
      expect(policy.maxBytes, 5 * 1024 * 1024);
      expect(policy.maxFiles, 5);
      expect(policy.shouldRotate(policy.maxBytes - 1), isFalse);
      expect(policy.shouldRotate(policy.maxBytes), isTrue);
      expect(policy.shouldRotate(policy.maxBytes + 1), isTrue);
    });
  });

  group('AppLogger', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('qbackup-log-test');
      await AppLogger.instance.init(directory: tempDir, enabled: true);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('写入结构化日志并脱敏敏感字段', () async {
      AppLogger.instance.info('rclone', 'engine_started', {
        'port': 5572,
        'password': 'secret-value',
      });

      final file = File('${tempDir.path}/qbackup.log');
      expect(await file.exists(), isTrue);
      final line = await file.readAsString();
      expect(line, contains('| INFO | rclone | engine_started'));
      expect(line, contains('port=5572'));
      expect(line, contains('password=***'));
      expect(line, isNot(contains('secret-value')));
    });

    test('开关关闭时不写文件', () async {
      AppLogger.instance.setEnabled(false);
      AppLogger.instance.info('core', 'should_not_appear', {'a': 1});

      final file = File('${tempDir.path}/qbackup.log');
      final text = await file.exists() ? await file.readAsString() : '';
      expect(text, isNot(contains('should_not_appear')));
    });

    test('异常日志带上类型、消息与堆栈', () async {
      try {
        throw StateError('boom');
      } on Object catch (error, stack) {
        AppLogger.instance.exception('webdav', 'request.failed', error, stack, {
          'url': 'https://nas.local/dav/',
        });
      }

      final text = await File('${tempDir.path}/qbackup.log').readAsString();
      expect(text, contains('request.failed'));
      expect(text, contains('StateError'));
      expect(text, contains('boom'));
      expect(text, contains('stack:'));
    });

    test('导出日志返回可读文件路径', () async {
      AppLogger.instance.warn('core', 'export_probe');
      final path = await AppLogger.instance.export();
      expect(path, isNotNull);
      final exported = File(path!);
      expect(await exported.exists(), isTrue);
      expect(await exported.readAsString(), contains('export_probe'));
    });
  });

  group('控制台句柄失效识别', () {
    test('认出 dart:io stdout 的异步写入失败', () {
      // Windows 从资源管理器启动的 GUI 进程没有控制台，stdout 写入会在
      // stream consumer 里异步抛「句柄无效」，跟业务无关，不该记成应用异常。
      const error = FileSystemException(
        'writeFrom failed',
        '',
        OSError('句柄无效。', 6),
      );
      final stack = StackTrace.fromString(
        '#0 _RandomAccessFile.writeFromSync (dart:io/file_impl.dart:999)\n'
        '#1 _StdConsumer.addStream.<anonymous closure> (dart:io/stdio.dart:328)\n'
        '#2 _IOSinkImpl.write (dart:io/io_sink.dart:293)\n'
        '#3 _StdSink.write (dart:io/stdio.dart:440)',
      );

      expect(AppLogger.isConsoleSinkFailure(error, stack), isTrue);
    });

    test('带路径的业务 IO 异常不误判', () {
      const error = FileSystemException(
        'Cannot copy file',
        'D:/Download/a.txt',
      );
      expect(
        AppLogger.isConsoleSinkFailure(error, StackTrace.current),
        isFalse,
      );
    });
  });
}
