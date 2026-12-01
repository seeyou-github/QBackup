import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/format/byte_format.dart';

void main() {
  group('byte_format', () {
    test('formatBytes 覆盖单位与小数位', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(1023), '1023 B');
      expect(formatBytes(1536), '1.5 KB');
      expect(formatBytes(12 * 1024 * 1024), '12.0 MB');
      expect(formatBytes(150 * 1024 * 1024), '150 MB');
      expect(formatBytes(3 * 1024 * 1024 * 1024), '3.0 GB');
    });

    test('formatSpeed 处理非法输入', () {
      expect(formatSpeed(0), '0 B/s');
      expect(formatSpeed(-1), '0 B/s');
      expect(formatSpeed(1536), '1.5 KB/s');
    });
  });
}
