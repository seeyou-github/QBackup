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

    test('mkdir fills in missing parents instead of 409', () async {
      // 单层 MKCOL 在父级不存在时会被服务端拒绝（409），
      // 界面上的「新建文件夹」不会遇到，但 CLI/恢复流程会从零建整条路径。
      await client.mkdir('A/B/C');

      expect(server.isDirectory('A'), isTrue);
      expect(server.isDirectory('A/B'), isTrue);
      expect(server.isDirectory('A/B/C'), isTrue);

      // 建完之后 PUT 到该目录下必须能落盘（父级缓存正确）。
      await client.upload('A/B/C/x.txt', Stream.value([1, 2, 3]), length: 3);
      expect(server.fileAt('A/B/C/x.txt'), [1, 2, 3]);
    });

    test('deleting a directory invalidates the ensured-parent cache', () async {
      await client.mkdir('Cache/Dir');
      await client.upload('Cache/Dir/a.txt', Stream.value([1]), length: 1);

      // 删掉整棵 Cache：缓存里 Cache 与 Cache/Dir 都已失效。
      await client.delete('Cache');
      expect(server.exists('Cache'), isFalse);

      // 重建同名目录后必须重新发 MKCOL，否则 PUT 会撞 409。
      await client.mkdir('Cache/Dir');
      await client.upload('Cache/Dir/b.txt', Stream.value([2]), length: 1);

      expect(server.isDirectory('Cache/Dir'), isTrue);
      expect(server.fileAt('Cache/Dir/b.txt'), [2]);
      expect(server.fileAt('Cache/Dir/a.txt'), isNull);
    });

    test('copy duplicates a file and a whole collection', () async {
      server.putFile('Docs/a.txt', [1, 2]);
      server.putFile('Docs/sub/b.txt', [3]);

      await client.copy('Docs/a.txt', 'Docs/a2.txt');
      expect(server.fileAt('Docs/a2.txt'), [1, 2]);

      // 集合整棵复制（Depth: infinity），源目录保持不变。
      await client.copy('Docs', 'DocsCopy');
      expect(server.isDirectory('DocsCopy'), isTrue);
      expect(server.fileAt('DocsCopy/a.txt'), [1, 2]);
      expect(server.fileAt('DocsCopy/sub/b.txt'), [3]);
      expect(server.fileAt('Docs/a.txt'), [1, 2]);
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

    test('abort 后旧客户端上的请求按 cancelled 收尾，不再冒裸 StateError',
        () async {
      client.abort();

      await expectLater(
        client.list(''),
        throwsA(
          isA<AppError>()
              .having(
                (e) => e.category,
                'category',
                AppErrorCategory.cancelled,
              )
              .having((e) => e.code, 'code', 'run.cancelled'),
        ),
      );
    });
  });
}
