import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/webdav/range_download.dart';
import 'package:qbackup/data/webdav/webdav_remote_service.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';

import '../../support/fake_credential_store.dart';
import '../../support/fake_webdav_server.dart';

void main() {
  late FakeWebDavServer server;
  late Directory dir;
  late InMemoryCredentialStore credentials;
  late List<int> content;

  RemoteConfig remote() => RemoteConfig(
    id: 'r1',
    name: 'NAS',
    kind: RemoteKind.webdav,
    webdav: WebDavRemoteConfig(
      url: server.baseUrl,
      username: 'user',
      passwordRef: 'remote.r1.password',
      allowInsecureHttp: true,
    ),
  );

  WebDavRemoteService service({
    int resumeThresholdBytes = 1,
    int segmentThresholdBytes = defaultSegmentThresholdBytes,
    int segmentSizeBytes = defaultSegmentSizeBytes,
    int downloadConcurrency = 3,
  }) => WebDavRemoteService(
    credentials,
    allowInsecureHttp: true,
    resumeThresholdBytes: resumeThresholdBytes,
    segmentThresholdBytes: segmentThresholdBytes,
    segmentSizeBytes: segmentSizeBytes,
    downloadConcurrency: downloadConcurrency,
  );

  setUp(() async {
    server = await FakeWebDavServer.start();
    credentials = InMemoryCredentialStore();
    await credentials.write('remote.r1.password', 'pass');
    dir = await Directory.systemTemp.createTemp('range_service');
    content = List<int>.generate(10, (i) => i);
    server.putDirectory('backup');
    server.putFile('backup/a.bin', content);
  });

  tearDown(() async {
    await server.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('大文件走 Range：已有 .partial 时从断点续传', () async {
    final local = '${dir.path}/a.bin';
    await File('$local.partial').writeAsBytes(content.sublist(0, 4));
    final dav = service();
    addTearDown(dav.close);

    final handle = await dav.download(remote(), 'backup/a.bin', local);
    await handle.done;

    expect(server.rangeHeaders, contains('bytes=4-'));
    expect(await File(local).readAsBytes(), content);
    expect(await File('$local.partial').exists(), isFalse);
  });

  test('服务端忽略 Range 时仍能下完整文件', () async {
    server.ignoreRange = true;
    final local = '${dir.path}/a.bin';
    await File('$local.partial').writeAsBytes(content.sublist(0, 4));
    final dav = service();
    addTearDown(dav.close);

    final handle = await dav.download(remote(), 'backup/a.bin', local);
    await handle.done;

    expect(await File(local).readAsBytes(), content);
  });

  test('分段并发：多段有界 Range 请求拼成完整文件', () async {
    final local = '${dir.path}/a.bin';
    // 10 字节按 4 字节切 → 0-3 / 4-7 / 8-9 三段。
    final dav = service(segmentThresholdBytes: 8, segmentSizeBytes: 4);
    addTearDown(dav.close);

    final handle = await dav.download(remote(), 'backup/a.bin', local);
    await handle.done;

    expect(await File(local).readAsBytes(), content);
    final ranges = server.rangeHeaders.whereType<String>().toList();
    expect(ranges, hasLength(3));
    expect(ranges.toSet(), {'bytes=0-3', 'bytes=4-7', 'bytes=8-9'});
    // 临时段文件与布局标记都清干净。
    expect(await File('$local.partial.json').exists(), isFalse);
    for (var index = 0; index < 3; index++) {
      expect(await File('$local.partial.$index').exists(), isFalse);
    }
  });

  test('小文件走整文件下载，不发 Range', () async {
    final local = '${dir.path}/a.bin';
    final dav = service(resumeThresholdBytes: 1024);
    addTearDown(dav.close);

    final handle = await dav.download(remote(), 'backup/a.bin', local);
    await handle.done;

    expect(server.rangeHeaders.whereType<String>(), isEmpty);
    expect(await File(local).readAsBytes(), content);
  });

  test('远端不存在时抛 config 错误且不留下目标文件', () async {
    final local = '${dir.path}/missing.bin';
    final dav = service();
    addTearDown(dav.close);

    final handle = await dav.download(remote(), 'backup/missing.bin', local);
    await expectLater(
      handle.done,
      throwsA(
        isA<AppError>().having(
          (error) => error.category,
          'category',
          AppErrorCategory.config,
        ),
      ),
    );
    expect(await File(local).exists(), isFalse);
  });
}
