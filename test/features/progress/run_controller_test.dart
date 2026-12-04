import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/data/repos/run_repository.dart';
import 'package:qbackup/data/repos/settings_repository.dart';
import 'package:qbackup/data/repos/task_repository.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/models/transfer_settings.dart';
import 'package:qbackup/domain/services/remote_service.dart';
import 'package:qbackup/features/progress/application/run_controller.dart';

import '../../support/fake_credential_store.dart';
import '../../support/fake_remote_service.dart';

class _TrackingService extends FakeRemoteService {
  final List<String> uploads = [];

  /// 只保留业务文件的上传。运行收尾会把哈希清单写到
  /// `.qbackup/manifest/`，那是派生元数据，不该混进「传了哪些文件」的断言。
  List<String> get payloads => [
    for (final path in uploads)
      if (!path.contains('/.qbackup/')) path,
  ];

  AppError? uploadError;

  /// 只让清单写入失败，业务文件照常传：模拟「文件都传完了，清单没写进去」。
  bool failManifest = false;

  /// 非 AppError 的失败：验证控制器不会因为「异常类型不认识」而卡住。
  Object? uploadFailure;

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    final failure = uploadFailure;
    if (failure != null) throw failure;
    if (failManifest && remotePath.contains('/.qbackup/')) {
      throw const AppError(
        AppErrorCategory.network,
        code: 'webdav.timeout',
        message: 'manifest timeout',
      );
    }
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
  late AppDatabase db;
  late _TrackingService service;
  late ProviderContainer container;
  late Directory dir;

  setUp(() async {
    db = AppDatabase(executor: NativeDatabase.memory());
    service = _TrackingService();
    await RemoteRepository(db).save(_remote);
    // 串行传输：cancel 用例断言「只完成了 a.txt」，并发会把两个文件一起传完。
    final settings = SettingsRepository(db);
    await settings.setString(uploadConcurrencyKey, '1');
    await settings.setString(downloadConcurrencyKey, '1');
    dir = await Directory.systemTemp.createTemp('run_controller');
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        remoteServiceProvider.overrideWithValue(service),
        credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await dir.delete(recursive: true);
    await db.close();
  });

  Future<void> write(String name, String content) async {
    final file = File('${dir.path}/$name');
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
  }

  test('start 完成后记录成功状态与日志', () async {
    await write('a.txt', 'abc');
    await write('b.txt', 'hello');
    final task = _task(dir.path);
    await TaskRepository(db).insert(task);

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
      RunPhase.verify,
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
    await TaskRepository(db).insert(task);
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

  test('auth 失败结束运行并保留错误码', () async {
    await write('a.txt', 'a');
    final task = _task(dir.path);
    await TaskRepository(db).insert(task);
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
    await TaskRepository(db).insert(task);
    final runs = RunRepository(db);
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
      RunPhase.verify,
      RunPhase.finalize,
    ]);
  });

  test('abandon 把中断运行标记为 cancelled', () async {
    final task = _task(dir.path);
    await TaskRepository(db).insert(task);
    final runs = RunRepository(db);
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
    await TaskRepository(db).insert(task);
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
      await TaskRepository(db).insert(task);
      service.failManifest = true;

      final notifier = container.read(runControllerProvider.notifier);
      await notifier.start(task);

      var state = container.read(runControllerProvider);
      expect(state.record!.status, RunStatus.partial);
      expect(state.record!.error!.code, manifestErrorCode);
      // 文件本身是传成功的，失败只在清单上。
      expect(state.record!.doneFiles, 1);

      service.failManifest = false;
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
      final persisted = (await RunRepository(db).find(state.record!.id))!;
      expect(persisted.status, RunStatus.success);
      expect(persisted.error, isNull);
    });

    test('补写仍失败时保持 partial 并带回错误码', () async {
      await write('a.txt', 'abc');
      final task = _task(dir.path);
      await TaskRepository(db).insert(task);
      service.failManifest = true;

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
      await TaskRepository(db).insert(task);
      service.uploadError = const AppError(
        AppErrorCategory.auth,
        code: 'webdav.unauthorized',
      );

      final notifier = container.read(runControllerProvider.notifier);
      await notifier.start(task);

      expect(await notifier.retryManifest(), isFalse);
    });
  });

  // ---------------------------------------------------------------- 远端下载
  //
  // 远端页的「下载」不是任务驱动：没有 Task、没有 RunRecord，只把远端条目
  // 落到本地目录，并让进度页能显示。这几条用例锁住「进度页能看到」这件事。

  group('startDownload', () {
    late _DownloadService downloader;

    setUp(() {
      downloader = _DownloadService();
      container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          remoteServiceProvider.overrideWithValue(downloader),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        ],
      );
    });

    const entries = [
      RemoteEntry(path: 'src/a.txt', isDirectory: false, size: 10),
      RemoteEntry(path: 'src/b.txt', isDirectory: false, size: 20),
    ];

    test('下载远端条目：进度、日志与标题都落到运行态', () async {
      final target = Directory('${dir.path}/dl');

      await container
          .read(runControllerProvider.notifier)
          .startDownload(
            remote: _remote,
            entries: entries,
            targetDir: target.path,
            label: '下载 2 项',
          );

      final state = container.read(runControllerProvider);
      expect(state.running, isFalse);
      expect(state.label, '下载 2 项');
      expect(state.errorCode, isNull);
      // 没有 RunRecord：下载不该在任务列表里留下运行记录。
      expect(state.record, isNull);
      // 临时运行标记：进度页据此把它当「本次会话的下载」，不进历史列表。
      expect(state.sessionOnly, isTrue);
      // 数据库里也没有任何运行记录——软件退出后这条下载就彻底消失了。
      expect(await RunRepository(db).listRecent(), isEmpty);
      expect(state.progress!.totalFiles, 2);
      expect(state.progress!.doneFiles, 2);
      expect(state.progress!.failedFiles, 0);
      expect(state.progress!.doneBytes, 30);
      // 日志里能逐个看到下了哪些文件。
      final done = [
        for (final event in state.log)
          if (event.phase == null && event.ok) event.path,
      ];
      expect(done, ['src/a.txt', 'src/b.txt']);
      // 落盘只保留条目名（远端完整路径由 plan 展开，本地按名字平铺）。
      expect(await File('${target.path}/a.txt').exists(), isTrue);
      expect(await File('${target.path}/b.txt').exists(), isTrue);
    });

    test('单个文件失败不影响其它文件，失败数进进度', () async {
      downloader.failing.add('src/a.txt');
      final target = Directory('${dir.path}/dl');

      await container
          .read(runControllerProvider.notifier)
          .startDownload(
            remote: _remote,
            entries: entries,
            targetDir: target.path,
            label: '下载 2 项',
          );

      final state = container.read(runControllerProvider);
      expect(state.running, isFalse);
      expect(state.progress!.doneFiles, 1);
      expect(state.progress!.failedFiles, 1);
      // 有文件失败就带错误码回去，但其它文件照常下完。
      expect(state.errorCode, 'webdav.downloadFailed');
      expect(await File('${target.path}/b.txt').exists(), isTrue);
    });

    test('取消后以 run.cancelled 收尾，不再继续下一个文件', () async {
      downloader.gate = Completer<void>();
      final target = Directory('${dir.path}/dl');
      final notifier = container.read(runControllerProvider.notifier);

      final running = notifier.startDownload(
        remote: _remote,
        entries: entries,
        targetDir: target.path,
        label: '下载 2 项',
      );
      // 等第一个文件真的开始下载，再按取消：取消标记会在下一个文件前生效。
      await downloader.started.future;
      expect(container.read(runControllerProvider).running, isTrue);
      notifier.cancel();
      downloader.gate!.complete();
      await running;

      final state = container.read(runControllerProvider);
      expect(state.running, isFalse);
      expect(state.errorCode, 'run.cancelled');
      // 第二个文件根本没发起下载。
      expect(downloader.downloads, ['src/a.txt']);
    });

    test('取消立刻断掉在途连接并亮出「正在取消」', () async {
      final abortable = _AbortableDownloadService()..gate = Completer<void>();
      final own = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          remoteServiceProvider.overrideWithValue(abortable),
          credentialStoreProvider.overrideWithValue(InMemoryCredentialStore()),
        ],
      );
      addTearDown(own.dispose);
      final notifier = own.read(runControllerProvider.notifier);

      final running = notifier.startDownload(
        remote: _remote,
        entries: entries,
        targetDir: '${dir.path}/dl-abort',
        label: '下载 2 项',
      );
      await abortable.started.future;

      notifier.cancel();
      // 只置取消位的话，正在流的文件会一直下完——用户看到的是「点了没反应」。
      // 所以既要断连接，也要立刻把状态改成「正在取消」。
      expect(own.read(runControllerProvider).cancelling, isTrue);
      expect(abortable.aborts, 1);
      // 连点两下不该重复断连。
      notifier.cancel();
      expect(abortable.aborts, 1);

      abortable.gate!.complete();
      await running;

      final state = own.read(runControllerProvider);
      expect(state.running, isFalse);
      expect(state.cancelling, isFalse);
      expect(state.errorCode, 'run.cancelled');
    });

    test('已有运行在跑时忽略新的下载', () async {
      downloader.gate = Completer<void>();
      final notifier = container.read(runControllerProvider.notifier);
      final first = notifier.startDownload(
        remote: _remote,
        entries: entries,
        targetDir: '${dir.path}/dl',
        label: '第一次',
      );
      await downloader.started.future;

      await notifier.startDownload(
        remote: _remote,
        entries: entries,
        targetDir: '${dir.path}/dl2',
        label: '第二次',
      );

      // 第二次被挡掉，标题还是第一次的。
      expect(container.read(runControllerProvider).label, '第一次');
      downloader.gate!.complete();
      await first;
    });
  });
}

/// 记录下载请求的假服务：可以指定哪些路径失败，也可以把下载挂在闸门上。
class _DownloadService extends FakeRemoteService {
  final Set<String> failing = {};
  final List<String> downloads = [];
  final Completer<void> started = Completer<void>();
  Completer<void>? gate;

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    downloads.add(remotePath);
    if (!started.isCompleted) started.complete();
    final target = File(localPath);
    await target.parent.create(recursive: true);
    await target.writeAsString('x');
    final waiting = gate;
    return TransferHandle(
      remotePath: remotePath,
      localPath: localPath,
      done: failing.contains(remotePath)
          ? Future.error(
              const AppError(
                AppErrorCategory.network,
                code: 'webdav.downloadFailed',
              ),
            )
          : (waiting?.future ?? Future.value()),
    );
  }
}

/// 支持「立刻断线」的下载服务：验证取消时控制器真的去断了底层连接。
class _AbortableDownloadService extends _DownloadService
    implements RemoteTransferAbort {
  int aborts = 0;

  @override
  void abortTransfers() => aborts++;
}
