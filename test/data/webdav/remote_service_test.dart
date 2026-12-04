import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/webdav/webdav_remote_service.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';

import '../../support/fake_credential_store.dart';
import '../../support/fake_webdav_server.dart';

void main() {
  late FakeWebDavServer server;
  late String baseUrl;
  late bool serverClosed;
  late InMemoryCredentialStore credentials;
  late WebDavRemoteService service;
  late Directory workspace;

  RemoteConfig config() => RemoteConfig(
    id: 'r1',
    name: 'NAS',
    kind: RemoteKind.webdav,
    webdav: WebDavRemoteConfig(
      url: baseUrl,
      username: 'user',
      passwordRef: 'r1',
      allowInsecureHttp: true,
    ),
  );

  setUp(() async {
    server = await FakeWebDavServer.start();
    baseUrl = server.baseUrl;
    serverClosed = false;
    credentials = InMemoryCredentialStore();
    await credentials.write('r1', 'pass');
    service = WebDavRemoteService(credentials);
    workspace = await Directory.systemTemp.createTemp('qbackup_test_');
  });

  tearDown(() async {
    service.close();
    if (!serverClosed) await server.close();
    await workspace.delete(recursive: true);
  });

  test('lists remote directories through the service', () async {
    server.putFile('照片/a.jpg', [1, 2, 3]);
    final cfg = config();

    final root = await service.list(cfg, '');
    expect(root.map((entry) => entry.path), ['照片']);

    final entries = await service.list(cfg, '照片');
    expect(entries.single.path, '照片/a.jpg');
    expect(entries.single.size, 3);
  });

  test('mkdir creates a remote directory', () async {
    await service.mkdir(config(), '备份');
    expect(server.isDirectory('备份'), isTrue);
  });

  test('upload streams a local file and creates parents', () async {
    final bytes = List<int>.generate(2048, (index) => index % 251);
    final local = File('${workspace.path}/data.bin');
    await local.writeAsBytes(bytes);

    final handle = await service.upload(
      config(),
      local.path,
      'backup/2026/data.bin',
    );
    await handle.done;

    expect(server.fileAt('backup/2026/data.bin'), bytes);
  });

  test('download writes a local file without leaving partials', () async {
    server.putFile('a/b.txt', [9, 8, 7]);
    final local = File('${workspace.path}/out/b.txt');

    final handle = await service.download(config(), 'a/b.txt', local.path);
    await handle.done;

    expect(await local.readAsBytes(), [9, 8, 7]);
    expect(await File('${local.path}.partial').exists(), isFalse);
  });

  test('failed download leaves neither target nor partial file', () async {
    final local = File('${workspace.path}/missing.bin');
    server.forcedStatus = 500;

    final handle = await service.download(config(), 'a/b.bin', local.path);
    await expectLater(
      handle.done,
      throwsA(
        isA<AppError>().having(
          (error) => error.category,
          'category',
          AppErrorCategory.server,
        ),
      ),
    );

    expect(await local.exists(), isFalse);
    expect(await File('${local.path}.partial').exists(), isFalse);
  });

  test('wrong stored password surfaces as auth error', () async {
    await credentials.write('r1', 'wrong');

    await expectLater(
      service.list(config(), ''),
      throwsA(
        isA<AppError>().having(
          (error) => error.category,
          'category',
          AppErrorCategory.auth,
        ),
      ),
    );
  });

  test('conflict status maps to a conflict error', () async {
    server.forcedStatus = 409;

    await expectLater(
      service.mkdir(config(), 'new'),
      throwsA(
        isA<AppError>().having(
          (error) => error.category,
          'category',
          AppErrorCategory.conflict,
        ),
      ),
    );
  });

  test('disconnected server surfaces as a network error', () async {
    await server.close();
    serverClosed = true;

    await expectLater(
      service.list(config(), ''),
      throwsA(
        isA<AppError>().having(
          (error) => error.category,
          'category',
          AppErrorCategory.network,
        ),
      ),
    );
  });

  test('capabilities probe works through the service', () async {
    server.davHeader = '1, 2, extended-mkcol';

    final caps = await service.capabilities(config());

    expect(caps.canWrite, isTrue);
    expect(caps.chunkUpload, isTrue);
  });

  test('rejects non-WebDAV remotes', () async {
    const lan = RemoteConfig(
      id: 'lan-1',
      name: 'Phone',
      kind: RemoteKind.lan,
      lan: LanRemoteConfig(fingerprint: 'fp', alias: 'Phone'),
    );

    await expectLater(
      service.list(lan, ''),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'remote.notWebdav',
        ),
      ),
    );
  });
}
