import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/webdav/webdav_client.dart';

import '../../support/fake_webdav_server.dart';

void main() {
  late FakeWebDavServer server;

  WebDavClient client({String password = 'pass'}) => WebDavClient(
    WebDavConfig(
      baseUrl: server.baseUrl,
      username: 'user',
      password: password,
      allowInsecureHttp: true,
    ),
  );

  setUp(() async {
    server = await FakeWebDavServer.start();
  });

  tearDown(() async {
    server.close();
  });

  group('probeCapabilities', () {
    test('detects write permission from OPTIONS Allow header', () async {
      final dav = client();
      addTearDown(dav.close);

      final caps = await dav.probeCapabilities();

      expect(caps.canWrite, isTrue);
      expect(caps.davClasses, containsAll(<String>['1', '2']));
      expect(caps.server, contains('FakeWebDav'));
      expect(caps.nextcloudChunking, isFalse);
      expect(caps.ocChecksum, isFalse);
    });

    test('reports missing write permission', () async {
      server.allowMethods = {'OPTIONS', 'GET', 'PROPFIND'};
      final dav = client();
      addTearDown(dav.close);

      final caps = await dav.probeCapabilities();

      expect(caps.canWrite, isFalse);
    });

    test('detects Nextcloud chunking from Server header', () async {
      server.serverHeader = 'Nextcloud';
      final dav = client();
      addTearDown(dav.close);

      final caps = await dav.probeCapabilities();

      expect(caps.nextcloudChunking, isTrue);
    });

    test('detects OC-Checksum from PROPFIND attribute', () async {
      server.putFile('a.bin', [1, 2], checksum: 'SHA1:DEADBEEF');
      final dav = client();
      addTearDown(dav.close);

      final caps = await dav.probeCapabilities();

      expect(caps.ocChecksum, isTrue);
    });

    test('OPTIONS 405 still counts as reachable', () async {
      // TeraCloud 对 OPTIONS 回 405，但 PROPFIND 正常；测试连接不能因此失败。
      server.optionsStatus = 405;
      final dav = client();
      addTearDown(dav.close);

      final caps = await dav.probeCapabilities();

      expect(caps.server, isNotNull);
    });

    test('repeated DAV headers do not break the probe', () async {
      // TeraCloud 会重复下发 DAV 头。HttpHeaders.value() 在多值时会抛
      // HttpException: More than one value for header dav，所以探测统一走
      // 多值安全的读头方式，这里保证重复头不会把连接判成失败。
      server.duplicateDavHeader = true;
      final dav = client();
      addTearDown(dav.close);

      final caps = await dav.probeCapabilities();

      expect(caps.server, isNotNull);
    });

    test('wrong credentials surface as auth errors', () async {
      final dav = client(password: 'wrong');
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
