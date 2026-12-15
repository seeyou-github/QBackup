import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/webdav/tera_cloud.dart';
import 'package:qbackup/data/webdav/webdav_client.dart';
import 'package:qbackup/features/remote/application/remote_quota.dart';

void main() {
  group('TeraCloudQuota', () {
    test('只识别 TeraCloud 域名，其它服务商不调用专用接口', () {
      expect(TeraCloudQuota.supportsHost('ogi.teracloud.jp'), isTrue);
      expect(TeraCloudQuota.supportsHost('sv1234.teracloud.jp'), isTrue);
      expect(TeraCloudQuota.supportsHost('TERACLOUD.JP'), isTrue);
      expect(TeraCloudQuota.supportsHost('dav.example.com'), isFalse);
      expect(TeraCloudQuota.supportsHost('teracloud.jp.evil.com'), isFalse);
      expect(TeraCloudQuota.supportsHost('notteracloud.jp'), isFalse);
      expect(TeraCloudQuota.supportsHost(''), isFalse);
    });

    test('接口地址按 WebDAV 节点域名推导', () {
      final uri = TeraCloudQuota.endpointFor(
        Uri.parse('https://ogi.teracloud.jp/dav/'),
      );
      expect(
        uri.toString(),
        'https://ogi.teracloud.jp/v2/api/ba/dataset/(capacity)',
      );
    });

    test('解析 __ROOT__ 的总容量与已用字节', () {
      final quota = TeraCloudQuota.parse(
        '{"result":0,"dataset":{"__ROOT__":{"quota":26843545600,'
        '"used":17730000000},"other":{"quota":1,"used":1}}}',
      );

      expect(quota, isNotNull);
      expect(quota!.totalBytes, 26843545600);
      expect(quota.usedBytes, 17730000000);
      expect(quota.freeBytes, 26843545600 - 17730000000);
    });

    test('result 非 0、缺字段、容量无效或非法 JSON 返回 null', () {
      expect(
        TeraCloudQuota.parse(
          '{"result":1,"dataset":{"__ROOT__":{"quota":1,"used":0}}}',
        ),
        isNull,
      );
      expect(TeraCloudQuota.parse('{"result":0,"dataset":{}}'), isNull);
      expect(
        TeraCloudQuota.parse(
          '{"result":0,"dataset":{"__ROOT__":{"quota":0,"used":0}}}',
        ),
        isNull,
      );
      expect(
        TeraCloudQuota.parse(
          '{"result":0,"dataset":{"__ROOT__":{"quota":100,"used":-1}}}',
        ),
        isNull,
      );
      expect(TeraCloudQuota.parse('not json'), isNull);
    });

    test('非 TeraCloud 节点不发容量请求，直接返回 null', () async {
      final client = WebDavClient(
        WebDavConfig(
          baseUrl: 'https://dav.example.com/dav/',
          username: 'u',
          password: 'p',
        ),
      );
      addTearDown(client.close);
      expect(await client.fetchStorageQuota(), isNull);
    });

    test('容量显示固定两位小数，与参考脚本一致', () {
      expect(formatQuotaBytes(25 * 1024 * 1024 * 1024), '25.00 GB');
      expect(formatQuotaBytes((8.49 * 1024 * 1024 * 1024).round()), '8.49 GB');
      expect(formatQuotaBytes(0), '0.00 B');
    });
  });
}
