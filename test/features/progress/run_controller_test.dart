import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/core/app_paths.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/data/repos/run_repository.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/data/repos/task_repository.dart';
import 'package:qbackup/data/verify/sync_snapshot.dart';
import 'package:qbackup/data/verify/sync_snapshot_locator.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/models/transfer_settings.dart';
import 'package:qbackup/domain/services/remote_service.dart';
import 'package:qbackup/features/progress/application/run_controller.dart';

import '../../support/fake_remote_service.dart';
import '../../support/tmp_config.dart';

class _TrackingService extends FakeRemoteService {
  final List<String> uploads = [];

  /// 只保留业务文件的上传。运行收尾会把哈希清单写到
  /// `.qbackup/manifest/`，那是派生元数据，不该混进「传了哪些文件」的断言。
  List<String> get payloads => [
    for (final path in uploads)
      if (!path.contains('/.qbackup/')) path,
  ];

  AppError? uploadError;

  /// 非 AppError 的失败：验证控制器不会因为「异常类型不认识」而卡住。
  Object? uploadFailure;

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
  }) async {
    final failure = uploadFailure;
    if (failure != null) throw failure;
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
  ),
);

Task _task(
  String localPath, {
  SyncDirection direction = SyncDirection.localToRemoteCopy,
}) => Task(
  id: 't1',
  name: '照片备份',
  direction: direction,
  mode: TransferMode.direct,
  local: LocalRoot.path(localPath),
  remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
);

void main() {
  late _TrackingService service;
  late ProviderContainer container;
  late Directory dir;
  late Directory syncDir;

  setUp(() async {
    await resetTmpConfig();
    service = _TrackingService();
    await RemoteRepository(tmpRemotes()).save(_remote);
    syncDir = await AppPaths.syncSnapshots();
    if (await syncDir.exists()) {
      await syncDir.delete(recursive: true);
      await syncDir.create(recursive: true);
    }
    // 串行传输：cancel 用例断言「只完成了 a.txt」，并发会把两个文件一起传完。
    final settings = SettingsRepository(tmpSettings());
    await settings.setString(uploadConcurrencyKey, '1');
    await settings.setString(downloadConcurrencyKey, '1');
    dir = await Directory.systemTemp.createTemp('run_controller');
    container = ProviderContainer(
      overrides: [remoteServiceProvider.overrideWithValue(service)],
    );
  });

  tearDown(() async {
    container.dispose();
    await dir.delete(recursive: true);
  });

  Future<void> write(String name, String content) async {
    final file = File('${dir.path}/$name');
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
  }

  /// 本地同步快照文件（与运行层用同一套命名规则）。
  File snapshotFile() => SyncSnapshotLocator(syncDir).fileFor(
    const SyncSnapshotTarget(kind: 'webdav', name: 'NAS', path: 'backup'),
  );

  test('start 完成后记录成功状态与日志', () async {
    await write('a.txt', 'abc');
    await write('b.txt', 'hello');
    final task = _task(dir.path);
    await TaskRepository(tmpTasks()).insert(task);

    await container.read(runControllerProvider.notifier).start(task);

    final state = container.read(runControllerProvider);
    expect(state.running, isFalse);
    expect(state.errorCode, isNull);
    expect(state.record!.status, RunStatus.success);
    expect(state.record!.doneFiles, 2);
    expect(state.progress, isNotNull);

    final phases = [
      for (final event in state.log)
        if (event.phase != null) event.phase,
    ];
    expect(phases, [
      RunPhase.preflight,
      RunPhase.scan,
      RunPhase.plan,
      RunPhase.transfer,
      RunPhase.finalize,
    ]);
    final done = [
      for (final event in state.log)
        if (event.phase == null && event.ok) event.path,
    ];
    expect(done.toSet(), {'a.txt', 'b.txt'});
  });

  test('cancel 中止运行并留下 cancelled 记录', () async {
    await write('a.txt', 'a');
    await write('b.txt', 'b');
    await write('c.txt', 'c');
    final task = _task(dir.path);
    await TaskRepository(tmpTasks()).insert(task);
    final controller = container.read(runControllerProvider.notifier);

    container.listen(runControllerProvider, (previous, next) {
      if (next.running && (next.progress?.doneFiles ?? 0) >= 1) {
        controller.cancel();
      }
    });

    await controller.start(task);

    final state = container.read(runControllerProvider);
    expect(state.running, isFalse);
    expect(state.errorCode, 'run.cancelled');
    expect(state.record!.status, RunStatus.cancelled);
    expect(service.uploads, hasLength(1));
  });

  test('pause 停下运行：记 paused、不给错误码，resume 接着跑', () async {
    await write('a.txt', 'a');
    await write('b.txt', 'b');
    await write('c.txt', 'c');
    final task = _task(dir.path);
    await TaskRepository(tmpTasks()).insert(task);
    final controller = container.read(runControllerProvider.notifier);

    // 只在第一次运行里暂停：resume 之后 doneFiles 从 1 起步，无条件暂停会
    // 让「继续」还没跑完就又被停住。
    var pausedOnce = false;
    container.listen(runControllerProvider, (previous, next) {
      if (!pausedOnce && next.running && (next.progress?.doneFiles ?? 0) >= 1) {
        pausedOnce = true;
        controller.pause();
      }
    });

    await controller.start(task);

    final paused = container.read(runControllerProvider);
    expect(paused.running, isFalse);
    expect(paused.pausing, isFalse);
    // 暂停不是失败：卡片上不该出现错误行。
    expect(paused.errorCode, isNull);
    expect(paused.record!.status, RunStatus.paused);
    expect(service.uploads, hasLength(1));

    // 继续：跳过已完成，剩下的接着传完。
    await controller.resume(task, paused.record!);
    final resumed = container.read(runControllerProvider);
    expect(resumed.running, isFalse);
    expect(resumed.record!.status, RunStatus.success);
    expect(resumed.record!.skippedFiles, 1);
    expect(service.payloads, ['backup/a.txt', 'backup/b.txt', 'backup/c.txt']);
  });

  test('auth 失败结束运行并保留错误码', () async {
    await write('a.txt', 'a');
    final task = _task(dir.path);
    await TaskRepository(tmpTasks()).insert(task);
    service.uploadError = const AppError(
      AppErrorCategory.auth,
      code: 'auth.invalid',
    );

    await container.read(runControllerProvider.notifier).start(task);

    final state = container.read(runControllerProvider);
    expect(state.running, isFalse);
    expect(state.errorCode, 'auth.invalid');
    expect(state.record!.status, RunStatus.failed);
  });

  test('resume 跳过已完成文件并成功收尾', () async {
    await write('a.txt', 'abc');
    await write('b.txt', 'hello');
    final task = _task(dir.path);
    await TaskRepository(tmpTasks()).insert(task);
    final runs = RunRepository.inDirectory(await tmpRunDirectory());
    final seeded = RunRecord(
      id: 'run-old',
      taskId: task.id,
      status: RunStatus.interrupted,
      phase: RunPhase.transfer,
      startedAt: DateTime.utc(2026, 12, 1),
      checkpoint: const {
        'completed': ['a.txt'],
        'failed': <String, String>{},
      },
    );
    await runs.save(seeded);

    await container.read(runControllerProvider.notifier).resume(task, seeded);

    final state = container.read(runControllerProvider);
    expect(state.running, isFalse);
    expect(state.errorCode, isNull);
    expect(state.record!.id, 'run-old');
    expect(state.record!.status, RunStatus.success);
    expect(state.record!.skippedFiles, 1);
    expect(service.payloads, ['backup/b.txt']);
    final phases = [
      for (final event in state.log)
        if (event.phase != null) event.phase,
    ];
    expect(phases, [
      RunPhase.preflight,
      RunPhase.scan,
      RunPhase.plan,
      RunPhase.transfer,
      RunPhase.finalize,
    ]);
  });

  test('abandon 把中断运行标记为 cancelled', () async {
    final task = _task(dir.path);
    await TaskRepository(tmpTasks()).insert(task);
    final runs = RunRepository.inDirectory(await tmpRunDirectory());
    final seeded = RunRecord(
      id: 'run-old',
      taskId: task.id,
      status: RunStatus.interrupted,
      phase: RunPhase.transfer,
      startedAt: DateTime.utc(2026, 12, 1),
      checkpoint: const {'completed': <String>[], 'failed': <String, String>{}},
    );
    await runs.save(seeded);

    await container.read(runControllerProvider.notifier).abandon(seeded);

    final state = container.read(runControllerProvider);
    expect(state.running, isFalse);
    expect(state.record!.status, RunStatus.cancelled);
    expect((await runs.find('run-old'))!.status, RunStatus.cancelled);
    expect(service.uploads, isEmpty);
  });

  test('非 AppError 的异常也会结束运行态，不会卡在传输中', () async {
    // 回归：以前 _execute 只 `on AppError`，本地目标缺清单抛的
    // PathNotFoundException 会一路冒到全局错误处理，running 永远为 true，
    // 界面就停在「传输」不动（进度条满格、取消按钮还在）。
    await write('a.txt', 'a');
    final task = _task(dir.path);
    await TaskRepository(tmpTasks()).insert(task);
    service.uploadFailure = const FileSystemException(
      'Cannot copy file',
      'D:/Download/Test/a.txt',
    );

    await container.read(runControllerProvider.notifier).start(task);

    final state = container.read(runControllerProvider);
    expect(state.running, isFalse);
    expect(state.errorCode, 'run.failed');
    expect(state.record!.status, RunStatus.failed);
  });

  test('校验失败不产生运行（记录为 null）', () async {
    final task = _task(dir.path).copyWith(name: '');
    await container.read(runControllerProvider.notifier).start(task);

    final state = container.read(runControllerProvider);
    expect(state.running, isFalse);
    expect(state.errorCode, 'task.invalid');
    expect(state.record, isNull);
    expect(service.uploads, isEmpty);
  });

  // ---------------------------------------------------------------- 清单补写

  group('retryManifest', () {
    test('清单写失败后只补写清单，记录从 partial 改回 success', () async {
      await write('a.txt', 'abc');
      final task = _task(dir.path);
      await TaskRepository(tmpTasks()).insert(task);
      // 用同名目录占住快照路径：临时文件写完后 rename 必然失败。
      final blocker = Directory(snapshotFile().path);
      await blocker.create(recursive: true);

      final notifier = container.read(runControllerProvider.notifier);
      await notifier.start(task);

      var state = container.read(runControllerProvider);
      expect(state.record!.status, RunStatus.partial);
      expect(state.record!.error!.code, manifestErrorCode);
      // 文件本身是传成功的，失败只在清单上。
      expect(state.record!.doneFiles, 1);

      await blocker.delete(recursive: true);
      final ok = await notifier.retryManifest();

      expect(ok, isTrue);
      state = container.read(runControllerProvider);
      expect(state.running, isFalse);
      expect(state.errorCode, isNull);
      expect(state.record!.status, RunStatus.success);
      expect(state.record!.error, isNull);
      // 业务文件没有重传。
      expect(service.payloads, ['backup/a.txt']);
      // 落库的也是修好的那条记录。
      final persisted = (await RunRepository.inDirectory(
        await tmpRunDirectory(),
      ).find(state.record!.id))!;
      expect(persisted.status, RunStatus.success);
      expect(persisted.error, isNull);
    });

    test('补写仍失败时保持 partial 并带回错误码', () async {
      await write('a.txt', 'abc');
      final task = _task(dir.path);
      await TaskRepository(tmpTasks()).insert(task);
      final blocker = Directory(snapshotFile().path);
      await blocker.create(recursive: true);

      final notifier = container.read(runControllerProvider.notifier);
      await notifier.start(task);
      final ok = await notifier.retryManifest();

      expect(ok, isFalse);
      final state = container.read(runControllerProvider);
      expect(state.running, isFalse);
      expect(state.record!.status, RunStatus.partial);
      expect(state.errorCode, manifestErrorCode);
    });

    test('错误码不是清单问题时拒绝补写', () async {
      await write('a.txt', 'abc');
      final task = _task(dir.path);
      await TaskRepository(tmpTasks()).insert(task);
      service.uploadError = const AppError(
        AppErrorCategory.auth,
        code: 'webdav.unauthorized',
      );

      final notifier = container.read(runControllerProvider.notifier);
      await notifier.start(task);

      expect(await notifier.retryManifest(), isFalse);
    });
  });
}
