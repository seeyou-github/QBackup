import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/security/local_field_codec.dart';
import 'package:qbackup/domain/models/remote.dart';

void main() {
  group('LanRemoteConfig', () {
    test('配对码密封往返、协议默认值兼容旧数据', () {
      final sealed = sealField('ABCD23EF');
      expect(sealed, startsWith('qb1:'));
      final cfg = LanRemoteConfig(
        fingerprint: 'fp-1',
        alias: '客厅电脑',
        host: '192.168.1.23',
        port: 53317,
        trusted: true,
        pairingCodeSealed: sealed,
      );
      final restored = LanRemoteConfig.fromJson(
        (jsonDecode(jsonEncode(cfg.toJson())) as Map).cast<String, dynamic>(),
      );
      expect(restored.fingerprint, 'fp-1');
      expect(restored.alias, '客厅电脑');
      expect(restored.host, '192.168.1.23');
      expect(restored.port, 53317);
      expect(restored.trusted, isTrue);
      expect(restored.pairingCode, 'ABCD23EF');
      expect(restored.hasPairingCode, isTrue);
      expect(restored.protocol, 1);
    });

    test('旧版只有指纹和名称的局域网配置仍可读取', () {
      final old = LanRemoteConfig.fromJson({
        'fingerprint': 'fp-old',
        'alias': '旧设备',
      });
      expect(old.fingerprint, 'fp-old');
      expect(old.host, isNull);
      expect(old.port, isNull);
      expect(old.trusted, isFalse);
      expect(old.protocol, 1);
      expect(old.pairingCode, '');
      expect(old.hasPairingCode, isFalse);
    });

    test('pairingCode 明文不会出现在序列化结果里', () {
      final sealed = sealField('ABCD23EF');
      final cfg = LanRemoteConfig(
        fingerprint: 'fp-1',
        alias: '客厅电脑',
        pairingCodeSealed: sealed,
      );
      final encoded = jsonEncode(cfg.toJson());
      expect(encoded.contains('ABCD23EF'), isFalse);
      expect(encoded.contains(sealed), isTrue);
    });
  });
}
