import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/security/local_field_codec.dart';
import 'package:qbackup/data/webdav/webdav_remote_service.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';

import '../../support/fake_webdav_server.dart';

void main() {
  late FakeWebDavServer server;
  late Directory dir;
  late File file;

  RemoteConfig remote() => RemoteConfig(
    id: 'r1',
    name: 'NAS',
    kind: RemoteKind.webdav,
    webdav: WebDavRemoteConfig(
      url: server.baseUrl,
      username: 'user',
      passwordSealed: sealField('pass'),
      allowInsecureHttp: true,
    ),
  );

  WebDavRemoteService service({
    int chunkThresholdBytes = 4,
    int chunkSizeBytes = 4,
    String Function()? transferIdFactory,
  }) => WebDavRemoteService(
    allowInsecureHttp: true,
    chunkThresholdBytes: chunkThresholdBytes,
    chunkSizeBytes: chunkSizeBytes,
    transferIdFactory: transferIdFactory,
  );

  setUp(() async {
    server = await FakeWebDavServer.start();
    dir = await Directory.systemTemp.createTemp('chunk_service');
    file = File('${dir.path}/big.bin');
    await file.writeAsBytes(List<int>.generate(10, (i) => i));
    server.putDirectory('backup');
  });

  tearDown(() async {
    await server.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('声明 extended-mkcol 的服务端：分块 PUT + MOVE 组装出完整文件', () async {
    server.davHeader = '1, 2, extended-mkcol';
    final dav = service();
    addTearDown(dav.close);

    final handle = await dav.upload(remote(), file.path, 'backup/big.bin');
    await handle.done;

    // 分块目录被清理，目标文件内容正确。
    expect(server.nodes.containsKey('backup/big.bin'), isTrue);
    expect(
      server.nodes['backup/big.bin']!.data,
      List<int>.generate(10, (i) => i),
    );
    expect(
      server.nodes.keys.where((key) => key.contains('-chunking-')),
      isEmpty,
    );
    // PUT 落在分块目录里，而不是目标路径。
    expect(server.putPaths, hasLength(3));
    expect(
      server.putPaths.every((path) => path.contains('-chunking-')),
      isTrue,
    );
  });

  test('续传：服务端已有分块被跳过，只补缺失块', () async {
    server.davHeader = '1, 2, extended-mkcol';
    // 预置前两块（块名=偏移），模拟上次中断留下的进度。
    server.putDirectory('backup/big.bin-chunking-fixed');
    server.putFile('backup/big.bin-chunking-fixed/0000000000', [0, 1, 2, 3]);
    server.putFile('backup/big.bin-chunking-fixed/0000000004', [4, 5, 6, 7]);

    final dav = service(transferIdFactory: () => 'fixed');
    addTearDown(dav.close);

    final handle = await dav.upload(remote(), file.path, 'backup/big.bin');
    await handle.done;

    // 只补最后一块。
    expect(server.putPaths, ['backup/big.bin-chunking-fixed/0000000008']);
    expect(
      server.nodes['backup/big.bin']!.data,
      List<int>.generate(10, (i) => i),
    );
  });

  test('未声明 extended-mkcol：整文件流式 PUT，不建分块目录', () async {
    final dav = service();
    addTearDown(dav.close);

    final handle = await dav.upload(remote(), file.path, 'backup/big.bin');
    await handle.done;

    expect(server.putPaths, ['backup/big.bin']);
    expect(
      server.nodes['backup/big.bin']!.data,
      List<int>.generate(10, (i) => i),
    );
  });

  test('文件小于阈值时仍走整文件 PUT', () async {
    server.davHeader = '1, 2, extended-mkcol';
    final dav = service(chunkThresholdBytes: 1024);
    addTearDown(dav.close);

    final handle = await dav.upload(remote(), file.path, 'backup/big.bin');
    await handle.done;

    expect(server.putPaths, ['backup/big.bin']);
  });

  test('同一文件两次上传用同一个分块会话，暂停后才找得到已传的块', () async {
    server.davHeader = '1, 2, extended-mkcol';
    final dav = service();
    addTearDown(dav.close);

    String chunkDirOf(List<String> paths) => paths
        .firstWhere((path) => path.contains('-chunking-'))
        .split('/')
        .firstWhere((segment) => segment.contains('-chunking-'));

    final first = await dav.upload(remote(), file.path, 'backup/big.bin');
    await first.done;
    final firstDir = chunkDirOf(server.putPaths);

    server.putPaths.clear();
    final second = await dav.upload(remote(), file.path, 'backup/big.bin');
    await second.done;

    // 会话 ID 由「文件 + 目标 + 大小 + mtime」派生：两次一致，续传时才能
    // 列出并跳过上一轮已上传的分块。
    expect(chunkDirOf(server.putPaths), firstDir);
  });
}
