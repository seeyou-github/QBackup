import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/data/local/local_remote_service.dart';
import 'package:qbackup/data/services/routing_remote_service.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_capabilities.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/services/remote_service.dart';

/// 记录调用、不真的联网的 WebDAV 替身。
class _RecordingWebDav
    implements RemoteService, RemoteFileRemover, RemoteFileMover {
  final List<String> calls = [];

  @override
  Future<RemoteCapabilities> capabilities(RemoteConfig cfg) async =>
      const RemoteCapabilities(canWrite: true, davClasses: ['1']);

  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) async {
    calls.add('list:$path');
    return const [];
  }

  @override
  Future<void> mkdir(RemoteConfig cfg, String path) async {}

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
  }) async => TransferHandle(
    remotePath: remotePath,
    localPath: localPath,
    done: Future<void>.value(),
  );

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async => TransferHandle(
    remotePath: remotePath,
    localPath: localPath,
    done: Future<void>.value(),
  );

  @override
  Future<void> delete(RemoteConfig cfg, String path) async {
    calls.add('delete:$path');
  }

  @override
  Future<void> move(RemoteConfig cfg, String from, String to) async {
    calls.add('move:$from->$to');
  }
}

void main() {
  late Directory root;
  late _RecordingWebDav webdav;
  late RoutingRemoteService routing;
  late RemoteConfig localCfg;
  late RemoteConfig webdavCfg;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('routing_remote');
    webdav = _RecordingWebDav();
    routing = RoutingRemoteService(webdav: webdav, local: LocalRemoteService());
    localCfg = RemoteConfig(
      id: 'local',
      name: 'local',
      kind: RemoteKind.local,
      local: LocalRemoteConfig(rootPath: root.path),
    );
    webdavCfg = const RemoteConfig(
      id: 'r1',
      name: 'NAS',
      kind: RemoteKind.webdav,
      webdav: WebDavRemoteConfig(url: 'https://nas.local/dav'),
    );
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('本地目标：删除/移动/区间读取都走文件系统', () async {
    File('${root.path}${Platform.pathSeparator}a.bin')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3, 4, 5]);

    final chunk = await routing.readRange(localCfg, 'a.bin', 1, 3);
    expect(chunk, [2, 3, 4]);

    await routing.move(localCfg, 'a.bin', 'b.bin');
    expect(
      File('${root.path}${Platform.pathSeparator}b.bin').existsSync(),
      isTrue,
    );

    await routing.delete(localCfg, 'b.bin');
    expect(
      File('${root.path}${Platform.pathSeparator}b.bin').existsSync(),
      isFalse,
    );

    // 全程不应该碰到 WebDAV 后端（之前本地目标直接调 webdav.delete
    // 会抛 remote.notWebdav，任务在传输阶段失败）。
    expect(webdav.calls, isEmpty);
  });

  test('WebDAV 目标仍走 WebDAV 后端', () async {
    await routing.delete(webdavCfg, 'a.bin');
    await routing.move(webdavCfg, 'a.bin', 'b.bin');

    expect(webdav.calls, ['delete:a.bin', 'move:a.bin->b.bin']);
  });
}
