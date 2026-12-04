import 'dart:io';

import 'package:drift/native.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/data/repos/run_repository.dart';
import 'package:qbackup/data/repos/task_repository.dart';
import 'package:qbackup/data/services/direct_run_service.dart';
import 'package:qbackup/data/verify/manifest.dart';
import 'package:qbackup/data/verify/matrix.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/models/transfer_settings.dart';
import 'package:qbackup/domain/retry/retry_policy.dart';
import 'package:qbackup/domain/run/progress.dart';
import 'package:qbackup/domain/services/remote_service.dart';

import '../../support/fake_remote_service.dart';

class _TrackingService extends FakeRemoteService {
  final List<String> uploads = [];

  /// 已写入远端的字节，供清单读取/合并用例断言。
  final Map<String, List<int>> files = {};
  AppError? uploadError;
  AppError? downloadError;

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    final error = uploadError;
    if (error != null) throw error;
    uploads.add(remotePath);
    files[remotePath] = await File(localPath).readAsBytes();
    // 模拟真实服务：文件传完时回报该文件的累计字节。
    onProgress?.call(files[remotePath]!.length);
    return super.upload(cfg, localPath, remotePath);
  }

  /// 只看业务文件的上传列表：清单（`.qbackup/manifest`）是运行的副产物，
  /// 不该污染「到底传了哪些文件」的断言。
  List<String> get payloads => [
    for (final path in uploads)
      if (!path.contains('/.qbackup/')) path,
  ];

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    final error = downloadError;
    if (error != null) throw error;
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
    passwordRef: 'remote.r1.password',
  ),
);

/// 会「记住上传内容」的假远端：`list` 按当前实际内容返回大小与 md5，
/// 用来验证上传后刷新条目（否则会拿传输前的旧哈希做比对）。
class _LiveRemoteService extends FakeRemoteService {
  final Map<String, List<int>> files = {};
  final List<String> uploads = [];

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    uploads.add(remotePath);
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

  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) async {
    final prefix = path.isEmpty ? '' : '$path/';
    return [
      for (final entry in files.entries)
        if (entry.key.startsWith(prefix) &&
            !entry.key.substring(prefix.length).contains('/'))
          RemoteEntry(
            path: entry.key,
            isDirectory: false,
            size: entry.value.length,
            serverChecksums: {'md5': md5.convert(entry.value).toString()},
          ),
    ];
  }
}

Task _task(
  String localPath, {
  SyncDirection direction = SyncDirection.localToRemoteSync,
  int maxDelete = 500,
  bool deleteGuard = true,
  ChecksumPolicy checksum = ChecksumPolicy.size,
}) => Task(
  id: 't1',
  name: '备份',
  direction: direction,
  mode: TransferMode.direct,
  checksum: checksum,
  local: LocalRoot.path(localPath),
  remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
  deleteGuardEnabled: deleteGuard,
  maxDelete: maxDelete,
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
);

void main() {
  late AppDatabase db;
  late RemoteRepository remotes;
  late TaskRepository tasks;
  late RunRepository runs;
  late _TrackingService service;
  late List<String> deletes;
  late DirectRunService runner;
  late Directory dir;

  setUp(() async {
    db = AppDatabase(executor: NativeDatabase.memory());
    remotes = RemoteRepository(db);
    tasks = TaskRepository(db);
    runs = RunRepository(db);
    service = _TrackingService();
    deletes = [];
    await remotes.save(_remote);
    runner = DirectRunService(
      service: service,
      remotes: remotes,
      tasks: tasks,
      runs: runs,
      delete: (cfg, path) async => deletes.add(path),
      retryFactory: () => RetryPolicy(sleep: (_) async {}, jitter: () => 1),
      idFactory: () => 'run-test',
      clock: () => DateTime.utc(2026, 12, 1, 9),
      deviceId: 'test-device',
      // 串行传输：这些用例断言「完成了哪几个文件」，并发跑会让中断点变得
      // 不确定（一次跑完两个文件，检查点里就不是「只完成一个」了）。
      transferSettings: const TransferSettings(
        uploadConcurrency: 1,
        downloadConcurrency: 1,
      ),
    );
    dir = await Directory.systemTemp.createTemp('direct_run');
    await tasks.insert(_task(dir.path));
  });
  tearDown(() async {
    await dir.delete(recursive: true);
    await db.close();
  });

  Future<void> write(String name, String content) async {
    final file = File('${dir.path}/$name');
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
  }

  DirectRunService runnerWithRead(
    Future<List<int>> Function(
      RemoteConfig cfg,
      String path,
      int offset,
      int length,
    )
    readRange, {
    VerifyMode mode = VerifyMode.fast,
  }) => DirectRunService(
    service: service,
    remotes: remotes,
    tasks: tasks,
    runs: runs,
    delete: (cfg, path) async => deletes.add(path),
    readRange: readRange,
    retryFactory: () => RetryPolicy(sleep: (_) async {}, jitter: () => 1),
    idFactory: () => 'run-test',
    clock: () => DateTime.utc(2026, 12, 1, 9),
    deviceId: 'test-device',
    verifyMode: mode,
  );

  test('本地→远端首次同步：上传全部文件并成功收尾', () async {
    await write('a.txt', 'abc');
    await write('sub/b.txt', 'hello');

    final snapshots = <RunProgress>[];
    final record = await runner.run(_task(dir.path), onProgress: snapshots.add);

    // 字节级回调 + 文件完成收口走的是绝对值：同一份字节不会算两遍。
    expect(snapshots, isNotEmpty);
    expect(snapshots.last.doneBytes, 8);
    expect(record.status, RunStatus.success);
    expect(record.phase, RunPhase.finalize);
    expect(record.plannedFiles, 2);
    expect(record.doneFiles, 2);
    expect(record.doneBytes, 8);
    expect(record.error, isNull);
    expect(service.payloads.toSet(), {'backup/a.txt', 'backup/sub/b.txt'});

    final checkpoint = record.checkpoint['completed'] as List;
    expect(checkpoint, containsAll(['a.txt', 'sub/b.txt']));

    final persisted = (await runs.latestForTask('t1'))!;
    expect(persisted.id, record.id);
    expect(persisted.status, RunStatus.success);
  });

  test('无变更运行不产生传输', () async {
    final record = await runner.run(_task(dir.path));

    expect(record.status, RunStatus.success);
    expect(record.plannedFiles, 0);
    expect(service.payloads, isEmpty);
    expect(await runs.listForTask('t1'), hasLength(1));
  });

  test('同步模式删除远端多余文件', () async {
    await write('a.txt', 'x');
    service.seed('r1', 'backup', [
      const RemoteEntry(path: 'backup/old.txt', isDirectory: false, size: 9),
    ]);

    final record = await runner.run(_task(dir.path));

    expect(record.status, RunStatus.success);
    expect(record.deletedFiles, 1);
    expect(deletes, ['backup/old.txt']);
    expect(service.payloads, ['backup/a.txt']);
  });

  test('复制模式保留远端多余文件', () async {
    await write('a.txt', 'x');
    service.seed('r1', 'backup', [
      const RemoteEntry(path: 'backup/old.txt', isDirectory: false, size: 9),
    ]);

    final record = await runner.run(
      _task(dir.path, direction: SyncDirection.localToRemoteCopy),
    );

    expect(record.status, RunStatus.success);
    expect(deletes, isEmpty);
  });

  test('删除数超过 max_delete 触发守卫，记录留失败', () async {
    service.seed('r1', 'backup', [
      for (var i = 0; i < 3; i++)
        RemoteEntry(path: 'backup/old$i.txt', isDirectory: false, size: 1),
    ]);

    await expectLater(
      runner.run(_task(dir.path, maxDelete: 1)),
      throwsA(
        isA<AppError>().having((error) => error.code, 'code', 'run.maxDelete'),
      ),
    );
    expect(deletes, isEmpty);

    final persisted = (await runs.latestForTask('t1'))!;
    expect(persisted.status, RunStatus.failed);
    expect(persisted.error!.code, 'run.maxDelete');
    expect(persisted.finishedAt, isNotNull);
  });

  test('取消进行中的运行：状态 cancelled，检查点保留已完成', () async {
    await write('a.txt', 'aaa');
    await write('b.txt', 'bbb');
    await write('c.txt', 'ccc');
    final task = _task(dir.path, direction: SyncDirection.localToRemoteCopy);

    await expectLater(
      runner.run(
        task,
        runId: 'run-cancel',
        onProgress: (progress) {
          if (progress.doneFiles == 1) runner.cancel('run-cancel');
        },
      ),
      throwsA(
        isA<AppError>().having(
          (error) => error.category,
          'category',
          AppErrorCategory.cancelled,
        ),
      ),
    );

    final persisted = (await runs.find('run-cancel'))!;
    expect(persisted.status, RunStatus.cancelled);
    expect((persisted.checkpoint['completed'] as List), hasLength(1));
    expect(service.payloads, hasLength(1));
  });

  test('从 interrupted 记录恢复：跳过已完成文件', () async {
    await write('a.txt', 'a');
    await write('b.txt', 'b');
    await runs.save(
      RunRecord(
        id: 'run-resume',
        taskId: 't1',
        status: RunStatus.interrupted,
        phase: RunPhase.transfer,
        startedAt: DateTime.utc(2026, 12, 1, 8),
        checkpoint: {
          'completed': ['a.txt'],
          'failed': <String, String>{},
        },
      ),
    );

    final record = await runner.resume('run-resume');

    expect(record.status, RunStatus.success);
    expect(record.skippedFiles, 1);
    expect(record.doneFiles, 1);
    expect(service.payloads, ['backup/b.txt']);
  });

  test('auth 失败致命：记录 failed 并抛出', () async {
    await write('a.txt', 'a');
    service.uploadError = const AppError(
      AppErrorCategory.auth,
      code: 'auth.invalid',
    );

    await expectLater(
      runner.run(_task(dir.path, direction: SyncDirection.localToRemoteCopy)),
      throwsA(
        isA<AppError>().having(
          (error) => error.category,
          'category',
          AppErrorCategory.auth,
        ),
      ),
    );

    final persisted = (await runs.latestForTask('t1'))!;
    expect(persisted.status, RunStatus.failed);
    expect(persisted.error!.code, 'auth.invalid');
  });

  test('远端不存在时前置失败，不产生运行记录', () async {
    final task = _task(dir.path).copyWith(
      remote: const WebDavTarget(remoteId: 'missing', path: ''),
    );
    await expectLater(
      runner.run(task),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'remote.notFound',
        ),
      ),
    );
    expect(await runs.listForTask('t1'), isEmpty);
  });

  test('非法任务在创建记录前拒绝', () async {
    await expectLater(
      runner.run(_task('').copyWith(name: '')),
      throwsA(
        isA<AppError>().having((error) => error.code, 'code', 'task.invalid'),
      ),
    );
  });

  test('sha256 策略：抽样回读通过后写入哈希清单', () async {
    await write('a.txt', 'abc');

    final record = await runnerWithRead((cfg, path, offset, length) async {
      expect(path, 'backup/a.txt');
      return 'abc'.codeUnits;
    }).run(_task(dir.path, checksum: ChecksumPolicy.sha256));

    expect(record.status, RunStatus.success);
    expect(record.error, isNull);
    expect(service.uploads.toSet(), {
      'backup/a.txt',
      'backup/.qbackup/manifest/t1.manifest.json.gz',
    });
  });

  test('抽样回读不一致：重传一次仍失败记 integrity 并保留部分完成', () async {
    await write('a.txt', 'abc');

    final record = await runnerWithRead(
      (cfg, path, offset, length) async => 'zzz'.codeUnits,
    ).run(_task(dir.path, checksum: ChecksumPolicy.sha256));

    expect(record.status, RunStatus.partial);
    expect(record.error!.code, 'integrity.failed');
    expect(
      service.uploads.where((path) => path == 'backup/a.txt'),
      hasLength(2),
    );
    expect(
      service.uploads,
      isNot(contains('backup/.qbackup/manifest/t1.manifest.json.gz')),
    );
  });

  group('清单 v2', () {
    const manifestPath = 'backup/.qbackup/manifest/t1.manifest.json.gz';

    VerifyManifest? savedManifest() {
      final bytes = service.files[manifestPath];
      return bytes == null ? null : VerifyManifest.decode(bytes);
    }

    VerifyManifest previousManifest(Map<String, ManifestFile> files) =>
        VerifyManifest(
          taskId: 't1',
          generatedAt: DateTime.utc(2026, 11, 1),
          files: files,
        );

    test('合并旧条目并写入策略与设备标识', () async {
      await write('a.txt', 'abc');
      service.files[manifestPath] = previousManifest(const {
        'old.txt': ManifestFile(size: 7, sha256: 'ff'),
        'a.txt': ManifestFile(size: 1, sha256: '00'),
      }).encode();

      await runner.run(_task(dir.path, checksum: ChecksumPolicy.sha256));

      final saved = savedManifest()!;
      expect(saved.version, VerifyManifest.currentVersion);
      expect(saved.policy, ChecksumPolicy.sha256);
      expect(saved.deviceId, 'test-device');
      // 本次没写到的条目原样保留
      expect(saved.files['old.txt']!.sha256, 'ff');
      // 本次写过的条目被覆盖
      expect(saved.files['a.txt']!.size, 3);
      expect(saved.files['a.txt']!.sha256, isNot('00'));
    });

    test('远端已删除的文件从清单中剔除', () async {
      await write('a.txt', 'x');
      service.seed('r1', 'backup', [
        const RemoteEntry(path: 'backup/old.txt', isDirectory: false, size: 9),
      ]);
      service.files[manifestPath] = previousManifest(const {
        'old.txt': ManifestFile(size: 9, sha256: 'ff'),
        'a.txt': ManifestFile(size: 1, sha256: '00'),
      }).encode();

      await runner.run(_task(dir.path, checksum: ChecksumPolicy.sha256));

      expect(deletes, ['backup/old.txt']);
      final saved = savedManifest()!;
      expect(saved.files.containsKey('old.txt'), isFalse);
      expect(saved.files.containsKey('a.txt'), isTrue);
    });

    test('旧清单损坏时整份重写，不影响运行成功', () async {
      await write('a.txt', 'abc');
      service.files[manifestPath] = 'broken payload'.codeUnits;

      final record = await runner.run(
        _task(dir.path, checksum: ChecksumPolicy.sha256),
      );

      expect(record.status, RunStatus.success);
      expect(savedManifest()!.files.keys, ['a.txt']);
    });

    test('读取旧清单报错时退化为整份重写', () async {
      await write('a.txt', 'abc');
      // 清单目录可写但不可读（例如被服务端策略拒绝）
      service.downloadError = const AppError(
        AppErrorCategory.config,
        code: 'webdav.forbidden',
      );

      final record = await runner.run(
        _task(dir.path, checksum: ChecksumPolicy.sha256),
      );

      expect(record.status, RunStatus.success);
      expect(savedManifest()!.files.keys, ['a.txt']);
    });

    test('补写清单：只重传清单，不动业务文件', () async {
      await write('a.txt', 'abc');
      final task = _task(dir.path, checksum: ChecksumPolicy.sha256);
      final record = await runner.run(task);
      expect(record.status, RunStatus.success);

      // 模拟「文件都传完了，清单没写进去」：远端清单消失。
      service.files.remove(manifestPath);
      service.uploads.clear();

      final error = await runner.rewriteManifest(task, record.id);

      expect(error, isNull);
      // 只补清单，业务文件一个都不该重传。
      expect(service.uploads, [manifestPath]);
      expect(service.payloads, isEmpty);
      final saved = savedManifest()!;
      expect(saved.files.keys, ['a.txt']);
      expect(saved.files['a.txt']!.size, 3);
    });

    test('补写清单仍失败时返回 integrity.manifest', () async {
      await write('a.txt', 'abc');
      final task = _task(dir.path, checksum: ChecksumPolicy.sha256);
      final record = await runner.run(task);
      service.files.remove(manifestPath);
      service.uploadError = const AppError(
        AppErrorCategory.network,
        code: 'webdav.timeout',
      );

      final error = await runner.rewriteManifest(task, record.id);

      expect(error!.code, 'integrity.manifest');
      expect(savedManifest(), isNull);
    });

    test('补写清单按运行明细重建，不重跑差异计划', () async {
      await write('a.txt', 'abc');
      await write('b.txt', 'de');
      final task = _task(dir.path, checksum: ChecksumPolicy.sha256);
      final record = await runner.run(task);
      service.files.remove(manifestPath);
      service.uploads.clear();

      // 运行结束后把本地文件改掉：补写清单用的是运行记录里的条目，
      // 不该因为「文件又变了」而把新内容写进清单。
      await write('a.txt', 'changed-content');

      final error = await runner.rewriteManifest(task, record.id);

      expect(error, isNull);
      final saved = savedManifest()!;
      expect(saved.files.keys.toSet(), {'a.txt', 'b.txt'});
      // 大小来自运行记录（3 字节），不是改动后的 15 字节。
      expect(saved.files['a.txt']!.size, 3);
    });
  });

  group('校验条目刷新', () {
    test('覆盖已有文件后按新哈希比对，不误报 integrity', () async {
      await write('a.txt', 'abc');
      final live = _LiveRemoteService();
      // 远端旧内容是 4 字节，触发一次覆盖上传
      live.files['backup/a.txt'] = 'wxyz'.codeUnits;
      final liveRunner = DirectRunService(
        service: live,
        remotes: remotes,
        tasks: tasks,
        runs: runs,
        retryFactory: () => RetryPolicy(sleep: (_) async {}, jitter: () => 1),
        idFactory: () => 'run-test',
        clock: () => DateTime.utc(2026, 12, 1, 9),
        deviceId: 'test-device',
      );

      final record = await liveRunner.run(
        _task(dir.path, checksum: ChecksumPolicy.md5),
      );

      expect(record.status, RunStatus.success);
      expect(record.error, isNull);
      expect(live.uploads, contains('backup/a.txt'));
      expect(
        live.uploads.where((path) => path == 'backup/a.txt'),
        hasLength(1),
      );
    });
  });

  group('严格校验', () {
    test('严格模式下全量回读一致则通过', () async {
      await write('a.txt', 'abc');

      final record = await runnerWithRead(
        (cfg, path, offset, length) async {
          expect(offset, 0);
          expect(length, 3);
          return 'abc'.codeUnits;
        },
        mode: VerifyMode.strict,
      ).run(_task(dir.path, checksum: ChecksumPolicy.sha256));

      expect(record.status, RunStatus.success);
      expect(record.error, isNull);
    });

    test('严格模式下篡改远端：重传一次后仍失败记 integrity', () async {
      await write('a.txt', 'abc');

      final record = await runnerWithRead(
        (cfg, path, offset, length) async => 'zzz'.codeUnits,
        mode: VerifyMode.strict,
      ).run(_task(dir.path, checksum: ChecksumPolicy.sha256));

      expect(record.status, RunStatus.partial);
      expect(record.error!.code, 'integrity.failed');
      expect(
        service.uploads.where((path) => path == 'backup/a.txt'),
        hasLength(2),
      );
    });

    test('严格模式对 size 策略也做内容比对', () async {
      await write('a.txt', 'abc');

      final record = await runnerWithRead(
        (cfg, path, offset, length) async => 'zzz'.codeUnits,
        mode: VerifyMode.strict,
      ).run(_task(dir.path, checksum: ChecksumPolicy.size));

      expect(record.status, RunStatus.partial);
      expect(record.error!.code, 'integrity.failed');
    });
  });
}
