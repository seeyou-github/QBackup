import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/features/remote/application/remote_properties.dart';

import '../../support/fake_remote_service.dart';

RemoteConfig _remote() => RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(
    url: 'https://nas.example.com/dav/',
    username: 'alice',
  ),
);

/// 可给指定目录的 list 装闸门的假远端：用来观察并发请求数与实时进度。
class _GatedService extends FakeRemoteService {
  final Map<String, Completer<void>> gates = {};
  final List<String> started = [];
  int inFlight = 0;
  int maxInFlight = 0;

  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) async {
    started.add(path);
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    try {
      final gate = gates[path];
      if (gate != null) await gate.future;
      return await super.list(cfg, path);
    } finally {
      inFlight--;
    }
  }
}

void main() {
  late FakeRemoteService service;

  setUp(() {
    service = FakeRemoteService();
  });

  test('递归累加子目录里的文件大小，并统计文件与文件夹数量', () async {
    service.seed('r1', 'Photos', [
      const RemoteEntry(path: 'Photos/a.txt', isDirectory: false, size: 1024),
      const RemoteEntry(path: 'Photos/sub', isDirectory: true),
      const RemoteEntry(path: 'Photos/empty', isDirectory: true),
    ]);
    service.seed('r1', 'Photos/sub', [
      const RemoteEntry(
        path: 'Photos/sub/b.bin',
        isDirectory: false,
        size: 2048,
      ),
      const RemoteEntry(path: 'Photos/sub/deep', isDirectory: true),
    ]);
    service.seed('r1', 'Photos/sub/deep', [
      const RemoteEntry(
        path: 'Photos/sub/deep/c.dat',
        isDirectory: false,
        size: 4096,
      ),
    ]);

    final stats = await collectRemoteFolderStats(service, _remote(), 'Photos');

    expect(stats.bytes, 1024 + 2048 + 4096);
    expect(stats.files, 3);
    // 不含被统计的 Photos 自己：只算子目录（含空目录）。
    expect(stats.folders, 3);
    expect(service.listCalls, hasLength(4));
  });

  test('空目录统计为零', () async {
    service.seed('r1', 'Empty', const []);

    final stats = await collectRemoteFolderStats(service, _remote(), 'Empty');

    expect(stats.bytes, 0);
    expect(stats.files, 0);
    expect(stats.folders, 0);
  });

  test('取消后不再继续拉目录，返回已累计的值', () async {
    service.seed('r1', 'Photos', [
      const RemoteEntry(path: 'Photos/a.txt', isDirectory: false, size: 100),
      const RemoteEntry(path: 'Photos/sub', isDirectory: true),
    ]);
    service.seed('r1', 'Photos/sub', [
      const RemoteEntry(
        path: 'Photos/sub/b.bin',
        isDirectory: false,
        size: 200,
      ),
    ]);

    var calls = 0;
    final stats = await collectRemoteFolderStats(
      service,
      _remote(),
      'Photos',
      isCancelled: () => calls++ > 0,
    );

    // 第一层统计完就被叫停：sub 还没展开。
    expect(stats.files, 1);
    expect(stats.bytes, 100);
    expect(service.listCalls, hasLength(1));
  });

  test('同一层目录并发拉取，并按目录回调实时进度', () async {
    final gated = _GatedService();
    gated.seed('r1', 'Photos', [
      for (var i = 0; i < 4; i++)
        RemoteEntry(path: 'Photos/d$i', isDirectory: true),
    ]);
    for (var i = 0; i < 4; i++) {
      gated.seed('r1', 'Photos/d$i', [
        RemoteEntry(path: 'Photos/d$i/f.txt', isDirectory: false, size: 10),
      ]);
      gated.gates['Photos/d$i'] = Completer<void>();
    }

    final progress = <RemoteFolderStats>[];
    final future = collectRemoteFolderStats(
      gated,
      _remote(),
      'Photos',
      concurrency: 3,
      onProgress: progress.add,
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    // 根目录列完，同一批最多 3 个子目录同时在途。
    expect(gated.started.where((path) => path != 'Photos'), hasLength(3));
    expect(gated.maxInFlight, 3);

    for (final gate in gated.gates.values) {
      gate.complete();
    }
    final stats = await future;

    expect(stats.files, 4);
    expect(stats.folders, 4);
    expect(stats.bytes, 40);
    expect(stats.scannedFolders, 5);
    expect(progress, hasLength(5));
    expect(progress.last.scannedFolders, 5);
    expect(progress.last.files, 4);
  });
}
