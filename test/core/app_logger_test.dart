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
      await AppLogger.instance.init(directory: tempDir);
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

    test('导出日志返回可读文件路径', () async {
      AppLogger.instance.warn('core', 'export_probe');
      final path = await AppLogger.instance.export();
      expect(path, isNotNull);
      final exported = File(path!);
      expect(await exported.exists(), isTrue);
      expect(await exported.readAsString(), contains('export_probe'));
    });
  });
}
