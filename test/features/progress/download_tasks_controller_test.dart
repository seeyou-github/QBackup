import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/local/download_task_store.dart';
import 'package:qbackup/domain/models/download_task.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/services/remote_service.dart';
import 'package:qbackup/features/progress/application/download_tasks_controller.dart';

import '../../support/fake_remote_service.dart';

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

/// 内存记录：单元测试里不做文件读写。
class _MemoryStore extends DownloadTaskStore {
  _MemoryStore([List<DownloadTask>? seed]) : saved = [...?seed], super('');

  List<DownloadTask> saved;
  int saves = 0;

  @override
  Future<List<DownloadTask>> load() async => saved;

  @override
  Future<void> save(List<DownloadTask> tasks) async {
    saved = [...tasks];
    saves++;
  }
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

/// 支持「立刻断线」的下载服务：验证取消时真的去断了底层连接。
class _AbortableDownloadService extends _DownloadService
    implements RemoteTransferAbort {
  int aborts = 0;

  @override
  void abortTransfers() => aborts++;
}

void main() {
  late Directory dir;
  late _MemoryStore store;
  late _DownloadService downloader;
  late ProviderContainer container;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('qbackup_dl_');
    store = _MemoryStore();
    downloader = _DownloadService();
    container = ProviderContainer(
      overrides: [
        downloadTaskStoreProvider.overrideWith((ref) async => store),
        remoteServiceProvider.overrideWithValue(downloader),
      ],
    );
  });

  tearDown(() {
    container.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  const entries = [
    RemoteEntry(path: 'src/a.txt', isDirectory: false, size: 10),
    RemoteEntry(path: 'src/b.txt', isDirectory: false, size: 20),
  ];

  DownloadTasksState state() => container.read(downloadTasksProvider);

  Future<void> start(String label, {String? target}) => container
      .read(downloadTasksProvider.notifier)
      .start(
        remote: _remote,
        entries: entries,
        targetDir: target ?? '${dir.path}/$label',
        label: label,
      );

  test('一条下载：跑完写进列表，状态、文件数与大小都对', () async {
    await start('a.txt');
    await Future<void>.delayed(Duration.zero);

    final task = state().tasks.single;
    expect(task.label, 'a.txt');
    expect(task.status, DownloadTaskStatus.success);
    expect(task.active, isFalse);
    expect(task.totalFiles, 2);
    expect(task.doneFiles, 2);
    expect(task.doneBytes, 30);
    expect(task.finishedAt, isNotNull);
    expect(task.errorCode, isNull);
    // 记录已落盘（开始一次、结束一次）。
    expect(store.saves, greaterThanOrEqualTo(2));
    expect(store.saved.single.status, DownloadTaskStatus.success);
    expect(File('${dir.path}/a.txt/a.txt').existsSync(), isTrue);
  });

  test('再下载第二条不会把第一条顶掉', () async {
    await start('a.txt');
    await start('b.txt');
    await Future<void>.delayed(Duration.zero);

    // 最新的在前，旧的仍在列表里、状态也没被改写。
    expect([for (final task in state().tasks) task.label], ['b.txt', 'a.txt']);
    expect(state().tasks[1].status, DownloadTaskStatus.success);
    expect(store.saved, hasLength(2));
  });

  test('两条下载可以同时跑，各自的进度互不干扰', () async {
    downloader.gate = Completer<void>();
    final first = start('a.txt');
    await downloader.started.future;
    final second = start('b.txt');
    // 让第二条也进入下载态（真实文件 I/O，得给它一点真实时间）。
    for (var i = 0; i < 100 && state().progress.length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }

    expect(state().tasks, hasLength(2));
    expect(
      [for (final task in state().tasks) task.status],
      [DownloadTaskStatus.running, DownloadTaskStatus.running],
    );
    // 每条都有自己的实时进度。
    expect(state().progress, hasLength(2));

    downloader.gate!.complete();
    await Future.wait([first, second]);
    expect(
      [for (final task in state().tasks) task.status],
      [DownloadTaskStatus.success, DownloadTaskStatus.success],
    );
    expect(state().progress, isEmpty);
  });

  test('单文件失败不影响其它文件，落成「部分完成」', () async {
    downloader.failing.add('src/a.txt');
    await start('a.txt');
    await Future<void>.delayed(Duration.zero);

    final task = state().tasks.single;
    expect(task.status, DownloadTaskStatus.partial);
    expect(task.doneFiles, 1);
    expect(task.failedFiles, 1);
    expect(task.errorCode, 'webdav.downloadFailed');
    expect(File('${dir.path}/a.txt/b.txt').existsSync(), isTrue);
  });

  test('取消：立刻标「正在取消」并断连，收尾记「已取消」且不再下后面的文件', () async {
    final abortable = _AbortableDownloadService()..gate = Completer<void>();
    container.dispose();
    container = ProviderContainer(
      overrides: [
        downloadTaskStoreProvider.overrideWith((ref) async => store),
        remoteServiceProvider.overrideWithValue(abortable),
      ],
    );

    final running = start('a.txt');
    await abortable.started.future;
    final id = state().tasks.single.id;

    container.read(downloadTasksProvider.notifier).cancel(id);
    // 只置标记的话，正在流的文件会下完才停——连接必须一起断。
    expect(state().cancelling, contains(id));
    expect(abortable.aborts, 1);
    // 连点两下不重复断连。
    container.read(downloadTasksProvider.notifier).cancel(id);
    expect(abortable.aborts, 1);

    abortable.gate!.complete();
    await running;

    final task = state().tasks.single;
    expect(task.status, DownloadTaskStatus.cancelled);
    expect(task.errorCode, 'run.cancelled');
    expect(state().cancelling, isEmpty);
    // 第二个文件根本没发起。
    expect(abortable.downloads, ['src/a.txt']);
  });

  test('重启后记录还在；没跑完的那条标成「已中断」', () async {
    final seeded = _MemoryStore([
      DownloadTask(
        id: 'dl-2',
        label: '没跑完.txt',
        status: DownloadTaskStatus.running,
        startedAt: DateTime.utc(2026, 12, 6, 10),
      ),
      DownloadTask(
        id: 'dl-1',
        label: '下完的.txt',
        status: DownloadTaskStatus.success,
        startedAt: DateTime.utc(2026, 12, 5, 10),
        finishedAt: DateTime.utc(2026, 12, 5, 10, 1),
        totalFiles: 2,
        doneFiles: 2,
      ),
    ]);
    final own = ProviderContainer(
      overrides: [
        downloadTaskStoreProvider.overrideWith((ref) async => seeded),
        remoteServiceProvider.overrideWithValue(downloader),
      ],
    );
    addTearDown(own.dispose);

    // 读取是异步的：等列表落地。
    for (var i = 0; i < 100 && !own.read(downloadTasksProvider).loaded; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }

    final tasks = own.read(downloadTasksProvider).tasks;
    expect([for (final task in tasks) task.label], ['没跑完.txt', '下完的.txt']);
    expect(tasks.first.status, DownloadTaskStatus.interrupted);
    expect(tasks.last.status, DownloadTaskStatus.success);
    expect(tasks.last.doneFiles, 2);
  });
}
