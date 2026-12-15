import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/lan/protocol.dart';

void main() {
  group('发现报文', () {
    test('公告报文编解码往返一致', () {
      const packet = LanDiscoveryPacket(
        type: LanDiscoveryPacket.typeAnnounce,
        fingerprint: 'fp-123',
        alias: '客厅电脑',
        platform: 'windows',
        port: 53317,
      );
      final parsed = LanDiscoveryPacket.tryParse(packet.encode());
      expect(parsed, isNotNull);
      expect(parsed!.type, LanDiscoveryPacket.typeAnnounce);
      expect(parsed.fingerprint, 'fp-123');
      expect(parsed.alias, '客厅电脑');
      expect(parsed.platform, 'windows');
      expect(parsed.port, 53317);
      expect(parsed.protocol, lanProtocolVersion);
    });

    test('拒绝其它应用、其它版本、非法端口与空指纹', () {
      Map<String, dynamic> base() => {
        'app': lanAppId,
        'protocol': lanProtocolVersion,
        'type': 'announce',
        'fingerprint': 'fp-1',
        'alias': 'A',
        'platform': 'android',
        'port': 53317,
      };
      List<int> encode(Map<String, dynamic> map) =>
          utf8.encode(jsonEncode(map));

      expect(LanDiscoveryPacket.tryParse(encode(base())), isNotNull);
      expect(
        LanDiscoveryPacket.tryParse(encode(base()..['app'] = 'localsend')),
        isNull,
      );
      expect(
        LanDiscoveryPacket.tryParse(encode(base()..['protocol'] = 2)),
        isNull,
      );
      expect(
        LanDiscoveryPacket.tryParse(encode(base()..['type'] = 'hello')),
        isNull,
      );
      expect(
        LanDiscoveryPacket.tryParse(encode(base()..['fingerprint'] = ' ')),
        isNull,
      );
      expect(
        LanDiscoveryPacket.tryParse(encode(base()..['port'] = 0)),
        isNull,
      );
      expect(
        LanDiscoveryPacket.tryParse(encode(base()..['port'] = 70000)),
        isNull,
      );
      expect(LanDiscoveryPacket.tryParse(utf8.encode('not json')), isNull);
    });

    test('缺失别名/平台时回退为可读默认值', () {
      final parsed = LanDiscoveryPacket.tryParse(
        utf8.encode(
          jsonEncode({
            'app': lanAppId,
            'protocol': lanProtocolVersion,
            'type': 'probe',
            'fingerprint': 'fp-2',
            'port': 12345,
          }),
        ),
      );
      expect(parsed, isNotNull);
      expect(parsed!.alias, isNotEmpty);
      expect(parsed.platform, isNotEmpty);
    });
  });

  group('错误响应映射', () {
    Map<String, dynamic> body(String code, {int? retryAfter, String? message}) => {
      'error': {
        'code': code,
        'message': ?message,
        'retryAfter': ?retryAfter,
      },
    };

    test('配对失败与锁定映射到 auth，并保留重试等待', () {
      final invalid = lanErrorFromResponse(401, body(lanErrPairingInvalid));
      expect(invalid.category, AppErrorCategory.auth);
      expect(invalid.code, lanErrPairingInvalid);
      expect(invalid.retryAfter, isNull);

      final locked = lanErrorFromResponse(
        429,
        body(lanErrPairingLocked, retryAfter: 45),
      );
      expect(locked.category, AppErrorCategory.auth);
      expect(locked.code, lanErrPairingLocked);
      expect(locked.retryAfter, const Duration(seconds: 45));
    });

    test('校验失败 / 磁盘满 / 服务异常分类正确', () {
      final mismatch = lanErrorFromResponse(422, body(lanErrVerifyMismatch));
      expect(mismatch.category, AppErrorCategory.integrity);
      final full = lanErrorFromResponse(507, body(lanErrDiskFull));
      expect(full.category, AppErrorCategory.disk);
      final server = lanErrorFromResponse(503, null);
      expect(server.category, AppErrorCategory.server);
      final busy = lanErrorFromResponse(409, body(lanErrTargetBusy));
      expect(busy.category, AppErrorCategory.conflict);
    });

    test('未知错误码按 HTTP 状态兜底，不把内部细节当用户说明', () {
      final error = lanErrorFromResponse(500, null);
      expect(error.category, AppErrorCategory.server);
      expect(error.code, lanErrServerUnavailable);
      expect(error.message, isNotEmpty);
    });
  });
}
