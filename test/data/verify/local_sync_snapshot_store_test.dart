import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/verify/local_sync_snapshot_store.dart';
import 'package:qbackup/data/verify/sync_snapshot.dart';
import 'package:qbackup/data/verify/sync_snapshot_locator.dart';
import 'package:qbackup/data/verify/sync_snapshot_store.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/services/remote_service.dart';

import '../../support/fake_remote_service.dart';

class _FakeService extends FakeRemoteService implements RemoteFileRemover {
  final Map<String, List<int>> files = {};
  final List<String> deleted = [];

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

  @override
  Future<void> delete(RemoteConfig cfg, String path) async {
    deleted.add(path);
    files.remove(path);
  }
}

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(url: 'https://nas.example.com/dav/'),
);

const _target = SyncSnapshotTarget(
  kind: 'webdav',
  name: 'NAS',
  path: 'Backup/Photos',
);

void main() {
  late Directory dir;
  late _FakeService service;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('sync-snapshot-local');
    service = _FakeService();
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  LocalSyncSnapshotStore store({SyncSnapshotStore? legacy}) =>
      LocalSyncSnapshotStore(
        target: _target,
        directory: dir,
        legacy: legacy,
        legacyRemover: service,
      );

  group('文件名', () {
    final locator = SyncSnapshotLocator(Directory('x'));

    test('远端：远程_设备名_路径.json，斜杠换成短横', () {
      expect(locator.fileNameFor(_target), '远程_NAS_Backup-Photos.json');
    });

    test('远端根目录用「根目录」占位', () {
      expect(
        locator.fileNameFor(
          const SyncSnapshotTarget(kind: 'webdav', name: 'NAS', path: ''),
        ),
        '远程_NAS_根目录.json',
      );
    });

    test('本地：本地_盘符_路径.json', () {
      expect(
        locator.fileNameFor(
          const SyncSnapshotTarget(
            kind: 'local',
            name: '本地',
            path: r'D:\Backup\Phone',
          ),
        ),
        '本地_D_Backup-Phone.json',
      );
    });

    test('远端路径区分大小写，本地路径忽略大小写', () {
      const remoteA = SyncSnapshotTarget(
        kind: 'webdav',
        name: 'NAS',
        path: 'Backup/Photos',
      );
      const remoteB = SyncSnapshotTarget(
        kind: 'webdav',
        name: 'NAS',
        path: 'backup/Photos',
      );
      expect(remoteA.matches(remoteB), isFalse);

      const localA = SyncSnapshotTarget(
        kind: 'local',
        name: '本地',
        path: r'D://Backup//Phone',
      );
      const localB = SyncSnapshotTarget(
        kind: 'local',
        name: '本地',
        path: 'd:/backup/phone',
      );
      expect(localA.matches(localB), isTrue);
    });

    test('非法字符统一换成短横，连续短横合并', () {
      expect(SyncSnapshotLocator.sanitize(r'a\\b/c:d*e'), 'a-b-c-d-e');
      expect(SyncSnapshotLocator.sanitize('---x---'), 'x');
    });
  });

  test('保存后读回：target 头与条目原样还原', () async {
    final s = store();
    await s.save(
      SyncSnapshot(
        generatedAt: DateTime.utc(2026, 12, 1),
        target: _target,
        files: {
          'a.txt': const SyncEntry(size: 3, md5: 'aa'),
          'b.txt': const SyncEntry(size: 4, adopted: true),
        },
      ),
    );

    final loaded = await s.load();
    expect(loaded.target!.path, 'Backup/Photos');
    expect(loaded.files['a.txt']!.md5, 'aa');
    expect(loaded.files['b.txt']!.adopted, isTrue);
    expect(loaded.files['b.txt']!.trusted, isTrue);
  });

  test('journal：每成功一个文件就能在重启后回放，不必整份重写', () async {
    final s = store();
    await s.save(
      SyncSnapshot(
        generatedAt: DateTime.utc(2026, 12, 1),
        target: _target,
        files: {'a.txt': const SyncEntry(size: 3, md5: 'aa')},
      ),
    );

    await s.recordPut(
      path: 'b.txt',
      size: 5,
      modified: DateTime.utc(2026, 12, 2, 8),
      md5: 'bb',
    );
    await s.recordDelete('a.txt');

    // 模拟进程重启：新建 store 再读。
    final reloaded = await store().load();
    expect(reloaded.files.containsKey('a.txt'), isFalse);
    expect(reloaded.files['b.txt']!.md5, 'bb');
    expect(reloaded.files['b.txt']!.modified, DateTime.utc(2026, 12, 2, 8));
  });

  test('只有 journal、没有主 JSON 也能恢复（首次运行中途崩溃）', () async {
    final s = store();
    await s.recordPut(path: 'a.txt', size: 3, md5: 'aa');

    final loaded = await store().load();
    expect(loaded.files['a.txt']!.md5, 'aa');
  });

  test('刷新时间戳只改 mtime，保留摘要与被接管标记', () async {
    final s = store();
    await s.save(
      SyncSnapshot(
        generatedAt: DateTime.utc(2026, 12, 1),
        target: _target,
        files: {'a.txt': const SyncEntry(size: 3, md5: 'aa', adopted: true)},
      ),
    );

    await s.recordRefresh(
      path: 'a.txt',
      modified: DateTime.utc(2026, 12, 5, 9),
    );

    final loaded = await store().load();
    expect(loaded.files['a.txt']!.md5, 'aa');
    expect(loaded.files['a.txt']!.adopted, isTrue);
    expect(loaded.files['a.txt']!.modified, DateTime.utc(2026, 12, 5, 9));
  });

  test('整份保存后 journal 被清掉', () async {
    final s = store();
    await s.recordPut(path: 'a.txt', size: 3, md5: 'aa');
    await s.save(await s.load());

    final file = await s.resolveFile();
    expect(s.journalFile(file).existsSync(), isFalse);
    expect(file.existsSync(), isTrue);
  });

  test('旧远端快照：本地没有时导入一次，并删除远端旧文件', () async {
    final legacy = SyncSnapshotStore(
      service: service,
      remote: _remote,
      remoteRoot: 'Backup/Photos',
    );
    service.files[legacy.pathFor()] = SyncSnapshot(
      generatedAt: DateTime.utc(2026, 12, 1),
      files: {'a.txt': const SyncEntry(size: 3, md5: 'aa')},
    ).encode();

    final loaded = await store(legacy: legacy).load();
    expect(loaded.files['a.txt']!.md5, 'aa');
    expect(service.deleted, [legacy.pathFor()]);
    // 导入的账本带上了目标身份，下次不再走远端。
    expect(loaded.target!.matches(_target), isTrue);

    // 第二次读取只读本地文件，不再访问远端。
    service.deleted.clear();
    await store(legacy: legacy).load();
    expect(service.deleted, isEmpty);
  });

  test('内容损坏 → snapshot.corrupt，绝不降级成空快照', () async {
    final s = store();
    final file = await s.resolveFile();
    await file.parent.create(recursive: true);
    await file.writeAsString('broken payload');

    await expectLater(
      s.load(),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'snapshot.corrupt',
        ),
      ),
    );
  });

  test('同名但 target 不同：当成另一个目标，不拿别人的账本当基准', () async {
    final primary = store().describe();
    final file = File(primary);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      SyncSnapshot(
        generatedAt: DateTime.utc(2026, 12, 1),
        target: const SyncSnapshotTarget(
          kind: 'webdav',
          name: '另一个NAS',
          path: 'Backup/Photos',
        ),
      ).encodeJson(),
    );

    // 换成一个带哈希的路径，绝不静默复用别人的条目。
    final s = store();
    expect((await s.resolveFile()).path, isNot(primary));
    await expectLater(
      s.load(),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'snapshot.notFound',
        ),
      ),
    );
  });

  test('目标端有内容却没有快照 → snapshot.missing；空目标端 → 冷启动', () async {
    final s = store();
    await expectLater(
      s.loadOrColdStart(targetHasPayload: true, remotePath: 'Backup/Photos'),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'snapshot.missing',
        ),
      ),
    );

    final cold = await s.loadOrColdStart(
      targetHasPayload: false,
      remotePath: 'Backup/Photos',
    );
    expect(cold.isEmpty, isTrue);
    expect(cold.target!.matches(_target), isTrue);
  });
}
