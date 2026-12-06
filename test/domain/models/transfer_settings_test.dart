import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/transfer_settings.dart';

void main() {
  group('TransferSettings 分段开关', () {
    test('出厂默认不分段，段长选项首项是「不分段」', () {
      const settings = TransferSettings();
      expect(settings.segmentSizeBytes, TransferSettings.segmentSizeOff);
      expect(settings.segmentEnabled, isFalse);
      expect(TransferSettings.segmentSizeChoices.first, 0);
    });

    test('fromMap 保留 0，越界才回默认', () {
      final off = TransferSettings.fromMap({
        segmentSizeKey: '0',
        segmentConcurrencyKey: '8',
      });
      expect(off.segmentSizeBytes, 0);
      expect(off.segmentConcurrency, 8);

      final tooSmall = TransferSettings.fromMap({segmentSizeKey: '123'});
      expect(
        tooSmall.segmentSizeBytes,
        TransferSettings.defaultSegmentSizeBytes,
      );

      final missing = TransferSettings.fromMap(const {});
      expect(missing.segmentSizeBytes, 0);
    });

    test('设置成正段长后分段启用', () {
      final settings = const TransferSettings().copyWith(
        segmentSizeBytes: 2 * 1024 * 1024,
      );
      expect(settings.segmentEnabled, isTrue);
    });

    test('toMap / fromMap 往返一致', () {
      const original = TransferSettings(
        uploadConcurrency: 3,
        downloadConcurrency: 4,
        segmentSizeBytes: 5 * 1024 * 1024,
        segmentConcurrency: 6,
      );
      expect(TransferSettings.fromMap(original.toMap()), original);
    });
  });
}
