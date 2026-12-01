import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/webdav/webdav_client.dart';

import '../../support/fake_webdav_server.dart';

void main() {
  late FakeWebDavServer server;
  late WebDavClient client;

  setUp(() async {
    server = await FakeWebDavServer.start();
    client = WebDavClient(
      WebDavConfig(
        baseUrl: server.baseUrl,
        username: 'user',
        password: 'pass',
        allowInsecureHttp: true,
      ),
    );
  });

  tearDown(() async {
    client.close();
    await server.close();
  });

  group('WebDavConfig', () {
    test('requires HTTPS unless explicitly allowed', () {
      expect(
        () => WebDavConfig(
          baseUrl: 'http://example.com/dav/',
          username: 'u',
          password: 'p',
        ),
        throwsA(
          isA<AppError>().having((e) => e.code, 'code', 'webdav.insecure'),
        ),
      );

      final config = WebDavConfig(
        baseUrl: 'http://example.com/dav',
        username: 'u',
        password: 'p',
        allowInsecureHttp: true,
      );
      expect(config.baseUrl.toString(), 'http://example.com/dav/');
    });

    test('rejects URLs without scheme or host', () {
      expect(
        () => WebDavConfig(
          baseUrl: 'not-a-url',
          username: 'u',
          password: 'p',
          allowInsecureHttp: true,
        ),
        throwsA(
          isA<AppError>().having((e) => e.code, 'code', 'webdav.invalidUrl'),
        ),
      );
    });
  });

  group('WebDavClient', () {
    test('lists directories with decoded names and metadata', () async {
      server.putFile(
        '摄影/照片 1.jpg',
        utf8.encode('hello'),
        modified: DateTime.utc(2026, 12, 1, 8),
        checksum: 'SHA1:DEADBEEF',
      );

      final root = await client.list('');
      expect(root.single.path, '摄影');
      expect(root.single.isDirectory, isTrue);

      final entries = await client.list('摄影');
      final file = entries.single;
      expect(file.path, '摄影/照片 1.jpg');
      expect(file.isDirectory, isFalse);
      expect(file.size, 5);
      expect(file.modified, DateTime.utc(2026, 12, 1, 8));
      expect(file.etag, isNotNull);
      expect(file.serverChecksums['sha1'], 'DEADBEEF');
    });

    test('uploads, reads back and stats a file with Unicode name', () async {
      final data = utf8.encode('QBackup 测试内容');

      await client.upload(
        'Backup/2026/照片 1.txt',
        Stream.value(data),
        length: data.length,
      );

      expect(server.fileAt('Backup/2026/照片 1.txt'), data);
      expect(await client.readFile('Backup/2026/照片 1.txt'), data);

      final entry = await client.stat('Backup/2026/照片 1.txt');
      expect(entry, isNotNull);
      expect(entry!.path, 'Backup/2026/照片 1.txt');
      expect(entry.size, data.length);
      expect(entry.isDirectory, isFalse);

      expect(await client.stat('missing.txt'), isNull);
    });

    test('mkdir is idempotent, move relocates, delete tolerates 404', () async {
      await client.mkdir('NewFolder');
      await client.mkdir('NewFolder');
      expect(server.isDirectory('NewFolder'), isTrue);

      await client.move('NewFolder', 'MovedFolder');
      expect(server.exists('NewFolder'), isFalse);
      expect(server.isDirectory('MovedFolder'), isTrue);

      await client.delete('MovedFolder');
      expect(server.exists('MovedFolder'), isFalse);
      await client.delete('MovedFolder');
    });

    test('wrong credentials map to auth errors', () async {
      final unauthorized = WebDavClient(
        WebDavConfig(
          baseUrl: server.baseUrl,
          username: 'user',
          password: 'wrong',
          allowInsecureHttp: true,
        ),
      );
      addTearDown(unauthorized.close);

      await expectLater(
        unauthorized.list(''),
        throwsA(
          isA<AppError>().having(
            (e) => e.category,
            'category',
            AppErrorCategory.auth,
          ),
        ),
      );
    });

    test('5xx maps to retryable server errors', () async {
      server.forcedStatus = 503;
      await expectLater(
        client.list(''),
        throwsA(
          isA<AppError>()
              .having((e) => e.category, 'category', AppErrorCategory.server)
              .having((e) => e.isRetryable, 'retryable', isTrue),
        ),
      );
    });

    test('429 maps to retryable server errors', () async {
      server.forcedStatus = 429;
      await expectLater(
        client.list(''),
        throwsA(
          isA<AppError>().having(
            (e) => e.category,
            'category',
            AppErrorCategory.server,
          ),
        ),
      );
    });

    test('follows 301 on a directory PROPFIND (TeraCloud style)', () async {
      server.putDirectory('App_Sync');
      server.putFile('App_Sync/a.txt', [1, 2, 3]);
      // 目录不带尾斜杠 → 301 → 带斜杠才有内容
      server.redirectDirectoryWithoutSlash = true;

      final entries = await client.list('App_Sync');

      expect(entries.map((e) => e.path), contains('App_Sync/a.txt'));
    });

    test('follows 301 when stat-ing a directory', () async {
      server.putDirectory('App_Sync');
      server.redirectDirectoryWithoutSlash = true;

      final entry = await client.stat('App_Sync');

      expect(entry, isNotNull);
      expect(entry!.isDirectory, isTrue);
    });

    test('301 without Location becomes webdav.redirect', () async {
      server.putDirectory('App_Sync');
      server.redirects['/dav/App_Sync/'] = '';

      await expectLater(
        client.list('App_Sync'),
        throwsA(
          isA<AppError>().having((e) => e.code, 'code', 'webdav.redirect'),
        ),
      );
    });

    test('stops after too many redirects', () async {
      server.putDirectory('App_Sync');
      // 自己指向自己 → 跳数超限
      server.redirects['/dav/App_Sync/'] = '/dav/App_Sync/';

      await expectLater(
        client.list('App_Sync'),
        throwsA(
          isA<AppError>().having(
            (e) => e.code,
            'code',
            anyOf('webdav.redirectLoop', 'webdav.redirect'),
          ),
        ),
      );
    });

    test('507 maps to a disk error', () async {
      server.forcedStatus = 507;
      await expectLater(
        client.list(''),
        throwsA(
          isA<AppError>()
              .having((e) => e.category, 'category', AppErrorCategory.disk)
              .having((e) => e.isRetryable, 'retryable', isFalse),
        ),
      );
    });
  });
}
