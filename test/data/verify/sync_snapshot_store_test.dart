import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/verify/sync_snapshot.dart';
import 'package:qbackup/data/verify/sync_snapshot_store.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/services/remote_service.dart';

import '../../support/fake_remote_service.dart';

class _LanMissingService extends _StoreService {
  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    throw const AppError(AppErrorCategory.config, code: 'lan.path.notFound');
  }
}

class _StoreService extends FakeRemoteService {
  final Map<String, List<int>> files = {};
  final List<({String from, String to})> moves = [];
  AppError? uploadError;

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
  }) async {
    final error = uploadError;
    if (error != null) throw error;
    files[remotePath] = await File(localPath).readAsBytes();
    return super.upload(cfg, localPath, remotePath);
  }

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    final bytes = files[remotePath];
    if (bytes == null) {
      throw const AppError(AppErrorCategory.config, code: 'webdav.notFound');
    }
    final target = File(localPath);
    await target.parent.create(recursive: true);
    await target.writeAsBytes(bytes);
    return super.download(cfg, remotePath, localPath);
  }
}

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(
    url: 'https://nas.example.com/dav/',
    username: 'alice',
  ),
);

void main() {
  final now = DateTime.utc(2026, 12, 10, 12);
  late _StoreService service;
  late SyncSnapshotStore store;

  setUp(() {
    service = _StoreService();
    store = SyncSnapshotStore(
      service: service,
      remote: _remote,
      remoteRoot: 'backup',
      move: (cfg, from, to) async {
        service.moves.add((from: from, to: to));
        final bytes = service.files.remove(from);
        if (bytes != null) service.files[to] = bytes;
      },
    );
  });

  test('路径按远端目录锚定，不含 taskId', () {
    expect(store.pathFor(), 'backup/.qbackup/sync.snapshot.json.gz');
  });

  test('两个不同的任务指向同一远端目录时，路径完全相同', () {
    final other = SyncSnapshotStore(
      service: service,
      remote: _remote,
      remoteRoot: 'backup',
    );
    expect(other.pathFor(), store.pathFor());
  });

  test('保存走「临时文件 + MOVE」原子替换', () async {
    await store.save(
      SyncSnapshot(
        generatedAt: now,
        files: {'a.txt': const SyncEntry(size: 3, md5: 'aa')},
      ),
    );

    expect(service.moves, hasLength(1));
    expect(service.moves.single.to, store.pathFor());
    expect(service.moves.single.from, '${store.pathFor()}.tmp');

    final saved = SyncSnapshot.decode(service.files[store.pathFor()]!);
    expect(saved.files['a.txt']!.md5, 'aa');
  });

  test('没有 MOVE 能力时直接写到目标路径', () async {
    final plain = SyncSnapshotStore(
      service: service,
      remote: _remote,
      remoteRoot: 'backup',
    );
    await plain.save(SyncSnapshot(generatedAt: now, files: const {}));

    expect(service.moves, isEmpty);
    expect(service.files.containsKey(plain.pathFor()), isTrue);
  });

  test('读不到快照 → snapshot.notFound（不是 null、不是空快照）', () async {
    await expectLater(
      store.load(),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'snapshot.notFound',
        ),
      ),
    );
  });

  test('LAN 远端返回 path.notFound 也归一成 snapshot.notFound', () async {
    final lanStore = SyncSnapshotStore(
      service: _LanMissingService(),
      remote: _remote,
      remoteRoot: 'Test',
      move: (cfg, from, to) async {},
    );
    await expectLater(
      lanStore.load(),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'snapshot.notFound',
        ),
      ),
    );
  });

  test('内容损坏 → snapshot.corrupt', () async {
    service.files[store.pathFor()] = 'broken'.codeUnits;

    await expectLater(
      store.load(),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'snapshot.corrupt',
        ),
      ),
    );
  });

  test('往返：保存后再读回，条目与摘要一致', () async {
    final snapshot = SyncSnapshot(
      generatedAt: now,
      files: {
        'dir/a.txt': SyncEntry(
          size: 12,
          mtime: '2026-12-01T08:30:00.000Z',
          md5: 'abc',
        ),
      },
    );
    await store.save(snapshot);

    final loaded = await store.load();
    expect(loaded.files['dir/a.txt']!.size, 12);
    expect(loaded.files['dir/a.txt']!.md5, 'abc');
  });

  group('loadOrColdStart 的三态', () {
    test('目标端为空 + 没有快照 → 冷启动，返回空快照', () async {
      final snapshot = await store.loadOrColdStart(
        targetHasPayload: false,
        remotePath: 'backup',
      );

      expect(snapshot.isEmpty, isTrue);
    });

    test('目标端有文件 + 没有快照 → snapshot.missing，绝不静默继续', () async {
      await expectLater(
        store.loadOrColdStart(targetHasPayload: true, remotePath: 'backup'),
        throwsA(
          isA<AppError>()
              .having((error) => error.code, 'code', 'snapshot.missing')
              .having((error) => error.message, 'message', 'backup'),
        ),
      );
    });

    test('快照损坏时即使目标端为空也原样报错', () async {
      service.files[store.pathFor()] = 'broken'.codeUnits;

      await expectLater(
        store.loadOrColdStart(targetHasPayload: false, remotePath: 'backup'),
        throwsA(
          isA<AppError>().having(
            (error) => error.code,
            'code',
            'snapshot.corrupt',
          ),
        ),
      );
    });
  });
}
