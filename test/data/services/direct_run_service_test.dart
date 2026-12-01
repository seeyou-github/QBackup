import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/data/repos/run_repository.dart';
import 'package:qbackup/data/repos/task_repository.dart';
import 'package:qbackup/data/services/direct_run_service.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/retry/retry_policy.dart';
import 'package:qbackup/domain/services/remote_service.dart';

import '../../support/fake_remote_service.dart';

class _TrackingService extends FakeRemoteService {
  final List<String> uploads = [];
  AppError? uploadError;

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath,
  ) async {
    final error = uploadError;
    if (error != null) throw error;
    uploads.add(remotePath);
    return super.upload(cfg, localPath, remotePath);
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

Task _task(
  String localPath, {
  SyncDirection direction = SyncDirection.localToRemoteSync,
  int maxDelete = 500,
  bool deleteGuard = true,
  ChecksumPolicy checksum = ChecksumPolicy.size,
  Concurrency concurrency = const Concurrency(upload: 2, download: 2),
}) => Task(
  id: 't1',
  name: '备份',
  direction: direction,
  mode: TransferMode.direct,
  checksum: checksum,
  local: LocalRoot.path(localPath),
  remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
  concurrency: concurrency,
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
    readRange,
  ) => DirectRunService(
    service: service,
    remotes: remotes,
    tasks: tasks,
    runs: runs,
    delete: (cfg, path) async => deletes.add(path),
    readRange: readRange,
    retryFactory: () => RetryPolicy(sleep: (_) async {}, jitter: () => 1),
    idFactory: () => 'run-test',
    clock: () => DateTime.utc(2026, 12, 1, 9),
  );

  test('本地→远端首次同步：上传全部文件并成功收尾', () async {
    await write('a.txt', 'abc');
    await write('sub/b.txt', 'hello');

    final record = await runner.run(_task(dir.path));

    expect(record.status, RunStatus.success);
    expect(record.phase, RunPhase.finalize);
    expect(record.plannedFiles, 2);
    expect(record.doneFiles, 2);
    expect(record.doneBytes, 8);
    expect(record.error, isNull);
    expect(service.uploads.toSet(), {'backup/a.txt', 'backup/sub/b.txt'});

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
    expect(service.uploads, isEmpty);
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
    expect(service.uploads, ['backup/a.txt']);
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
    final task = _task(
      dir.path,
      direction: SyncDirection.localToRemoteCopy,
      concurrency: const Concurrency(upload: 1, download: 1),
    );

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
    expect(service.uploads, hasLength(1));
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
    expect(service.uploads, ['backup/b.txt']);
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
}
