import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/webdav/capability.dart';
import 'package:qbackup/data/webdav/webdav_client.dart';
import 'package:qbackup/domain/models/remote_capabilities.dart';

import '../../support/fake_webdav_server.dart';

const _nextcloudRoot =
    '<?xml version="1.0" encoding="utf-8"?>'
    '<d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns" '
    'xmlns:nc="http://nextcloud.org/ns">'
    '<d:response><d:href>/dav/</d:href><d:propstat><d:prop>'
    '<d:resourcetype><d:collection/></d:resourcetype>'
    '<nc:quota-available-bytes>107374182400</nc:quota-available-bytes>'
    '<nc:quota-used-bytes>21474836480</nc:quota-used-bytes>'
    '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>'
    '<d:response><d:href>/dav/a.bin</d:href><d:propstat><d:prop>'
    '<d:getcontentlength>10</d:getcontentlength>'
    '<oc:checksum>SHA1:ABCDEF</oc:checksum>'
    '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>'
    '</d:multistatus>';

const _genericRoot =
    '<?xml version="1.0" encoding="utf-8"?>'
    '<d:multistatus xmlns:d="DAV:">'
    '<d:response><d:href>/dav/</d:href><d:propstat><d:prop>'
    '<d:resourcetype><d:collection/></d:resourcetype>'
    '<oc:checksum/>'
    '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>'
    '</d:multistatus>';

void main() {
  group('CapabilityProbe.parse', () {
    test('Nextcloud：版本、配额、分块与 OC-Checksum 一并识别', () {
      final caps = CapabilityProbe.parse(
        allow: 'OPTIONS, GET, PUT, MKCOL, PROPFIND, MOVE',
        dav: '1, 2, 3, extended-mkcol',
        server: 'Nextcloud/27.1.4 (Apache/2.4)',
        rootXml: _nextcloudRoot,
      );

      expect(caps.nextcloudChunking, isTrue);
      expect(caps.nextcloudVersion, '27.1.4');
      expect(caps.quotaAvailableBytes, 107374182400);
      expect(caps.quotaUsedBytes, 21474836480);
      expect(caps.ocChecksum, isTrue);
      expect(caps.canWrite, isTrue);
      expect(caps.davClasses, contains('extended-mkcol'));
      expect(caps.chunkThresholdBytes, defaultChunkThresholdBytes);
    });

    test('ownCloud 大写写法同样识别版本', () {
      final caps = CapabilityProbe.parse(
        server: 'ownCloud 10.11.0',
        allow: 'OPTIONS, PUT, MKCOL',
      );

      expect(caps.nextcloudVersion, '10.11.0');
      expect(caps.nextcloudChunking, isTrue);
    });

    test('通用 mod_dav：无分块、无配额、无服务端哈希', () {
      final caps = CapabilityProbe.parse(
        allow: 'OPTIONS, GET, PUT, MKCOL, PROPFIND',
        dav: '1, 2',
        server: 'Apache/2.4.57 (Unix) mod_dav/1.0',
        rootXml: _genericRoot,
      );

      expect(caps.nextcloudChunking, isFalse);
      expect(caps.nextcloudVersion, isNull);
      expect(caps.quotaAvailableBytes, isNull);
      expect(caps.quotaUsedBytes, isNull);
      // 空的 <oc:checksum/> 不代表支持，必须有值。
      expect(caps.ocChecksum, isFalse);
      expect(caps.canWrite, isTrue);
    });

    test('缺 MKCOL 仍算可写：Allow 是针对该资源的，不等于子目录只读', () {
      final caps = CapabilityProbe.parse(
        allow: 'OPTIONS, GET, PUT, DELETE, PROPFIND',
        dav: '1',
        server: 'nginx',
      );

      expect(caps.nextcloudChunking, isFalse);
      expect(caps.canWrite, isTrue);
      expect(caps.ocChecksum, isFalse);
    });

    test('TeraCloud 形态：根目录 Allow 无 PUT/MKCOL，但有 DELETE/MOVE', () {
      // 实测 https://ogi.teracloud.jp/dav/ 的 OPTIONS 原文。
      final caps = CapabilityProbe.parse(
        allow:
            'OPTIONS,GET,HEAD,POST,DELETE,TRACE,PROPFIND,PROPPATCH,'
            'COPY,MOVE,LOCK,UNLOCK',
        dav: '1,2, <http://apache.org/dav/propset/fs/1>',
        server: 'Apache',
      );

      expect(caps.canWrite, isTrue, reason: '根目录的 Allow 不能否定子目录写权限');
    });

    test('只有读方法时判为只读', () {
      final caps = CapabilityProbe.parse(
        allow: 'OPTIONS, GET, HEAD, PROPFIND',
        dav: '1',
        server: 'nginx',
      );

      expect(caps.canWrite, isFalse);
    });

    test('OPTIONS 拿不到 Allow 时不判为只读', () {
      // TeraCloud 对 OPTIONS 回 405，探测拿不到任何方法；此时「问不到」
      // 不能被当成「不能写」，否则可写的服务器在界面上被标成只读。
      final caps = CapabilityProbe.parse(server: 'Apache', dav: '1, 2');

      expect(caps.canWrite, isTrue);
    });

    test('配额为 -3（不限/未知）时归一成 null', () {
      const xml =
          '<d:multistatus xmlns:d="DAV:" '
          'xmlns:nc="http://nextcloud.org/ns"><d:response><d:propstat>'
          '<d:prop><nc:quota-available-bytes>-3</nc:quota-available-bytes>'
          '</d:prop></d:propstat></d:response></d:multistatus>';
      final caps = CapabilityProbe.parse(rootXml: xml);

      expect(caps.quotaAvailableBytes, isNull);
    });

    test('XML 损坏时不影响其它能力，配额按未知处理', () {
      final caps = CapabilityProbe.parse(
        allow: 'OPTIONS, PUT, MKCOL',
        server: 'Nextcloud/28.0.1',
        rootXml: '<d:multistatus><broken>',
      );

      expect(caps.nextcloudChunking, isTrue);
      expect(caps.nextcloudVersion, '28.0.1');
      expect(caps.quotaAvailableBytes, isNull);
      expect(caps.ocChecksum, isFalse);
    });

    test('自定义阈值透传', () {
      final caps = CapabilityProbe.parse(
        server: 'Nextcloud/27',
        chunkThresholdBytes: 1024,
      );
      expect(caps.chunkThresholdBytes, 1024);
    });
  });

  group('RemoteCapabilities.shouldChunk', () {
    test('仅 Nextcloud 且达到阈值才分块', () {
      const caps = RemoteCapabilities(nextcloudChunking: true);
      expect(caps.shouldChunk(defaultChunkThresholdBytes - 1), isFalse);
      expect(caps.shouldChunk(defaultChunkThresholdBytes), isTrue);

      const plain = RemoteCapabilities();
      expect(plain.shouldChunk(defaultChunkThresholdBytes * 10), isFalse);
      expect(plain.supportsChunking, isFalse);
    });
  });

  group('probeCapabilities 集成', () {
    late FakeWebDavServer server;

    WebDavClient client() => WebDavClient(
      WebDavConfig(
        baseUrl: server.baseUrl,
        username: 'user',
        password: 'pass',
        allowInsecureHttp: true,
      ),
    );

    setUp(() async {
      server = await FakeWebDavServer.start();
    });

    tearDown(() async {
      await server.close();
    });

    test('从 Server 头取版本，从根 PROPFIND 取配额', () async {
      server.serverHeader = 'Nextcloud/27.1.4 (Apache)';
      server.quotaAvailableBytes = 5000;
      server.quotaUsedBytes = 1000;
      final dav = client();
      addTearDown(dav.close);

      final caps = await dav.probeCapabilities();

      expect(caps.nextcloudVersion, '27.1.4');
      expect(caps.quotaAvailableBytes, 5000);
      expect(caps.quotaUsedBytes, 1000);
      expect(caps.nextcloudChunking, isTrue);
    });

    test('能力结果按客户端缓存，refresh 才重新探测', () async {
      final dav = client();
      addTearDown(dav.close);

      final first = await dav.probeCapabilities();
      server.serverHeader = 'Nextcloud/28.0.0';
      final cached = await dav.probeCapabilities();
      final refreshed = await dav.probeCapabilities(refresh: true);

      expect(identical(first, cached), isTrue);
      expect(refreshed.nextcloudVersion, '28.0.0');
    });

    test('错误口令在能力探测阶段就暴露 auth', () async {
      final dav = WebDavClient(
        WebDavConfig(
          baseUrl: server.baseUrl,
          username: 'user',
          password: 'wrong',
          allowInsecureHttp: true,
        ),
      );
      addTearDown(dav.close);

      await expectLater(
        dav.probeCapabilities(),
        throwsA(
          isA<AppError>().having(
            (error) => error.category,
            'category',
            AppErrorCategory.auth,
          ),
        ),
      );
    });
  });
}
