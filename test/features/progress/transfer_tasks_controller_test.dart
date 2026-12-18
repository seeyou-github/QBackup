import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/local/transfer_item_store.dart';
import 'package:qbackup/data/local/transfer_task_store.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/models/transfer_task.dart';
import 'package:qbackup/domain/services/remote_service.dart';
import 'package:qbackup/features/progress/application/transfer_tasks_controller.dart';

import '../../support/fake_remote_service.dart';
import '../../support/tmp_config.dart';

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(
    url: 'https://nas.example.com/dav/',
    username: 'alice',
  ),
);

/// 内存记录：单元测试里不做文件读写。
class _MemoryStore extends TransferTaskStore {
  _MemoryStore([List<TransferTask>? seed]) : saved = [...?seed], super('');

  List<TransferTask> saved;
  int saves = 0;

  @override
  Future<List<TransferTask>> load() async => saved;

  @override
  Future<void> save(List<TransferTask> tasks) async {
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

/// 记录上传请求的假服务：按真实文件大小回调一次进度，可指定失败、可挂闸门。
class _UploadService extends FakeRemoteService {
  final Set<String> failing = {};
  final List<String> uploads = [];
  final Completer<void> started = Completer<void>();
  Completer<void>? gate;

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
  }) async {
    uploads.add(remotePath);
    if (!started.isCompleted) started.complete();
    final file = File(localPath);
    if (!file.existsSync()) {
      // 真实实现遇到读不到的文件会抛 io.local。
      return TransferHandle(
        remotePath: remotePath,
        localPath: localPath,
        done: Future.error(
          const AppError(AppErrorCategory.disk, code: 'io.local'),
        ),
      );
    }
    onProgress?.call(await file.length());
    final waiting = gate;
    return TransferHandle(
      remotePath: remotePath,
      localPath: localPath,
      done: failing.contains(remotePath)
          ? Future.error(
              const AppError(
                AppErrorCategory.network,
                code: 'webdav.uploadFailed',
                message: 'HTTP 507 for /dav/dst/a.txt: insufficient storage',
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

/// 支持「立刻断线」的上传服务：暂停时把在途文件的 done 挂上错误，
/// 模拟真实实现里 PUT 被中断。
class _AbortableUploadService extends _UploadService
    implements RemoteTransferAbort {
  int aborts = 0;

  @override
  void abortTransfers() {
    aborts++;
    final waiting = gate;
    if (waiting != null && !waiting.isCompleted) {
      // 真实实现里断连是异步报错的（HTTP 客户端回调）。这里也排到微任务里：
      // 暂停紧接着断连时，服务层还没把 done 挂上监听，同步 completeError
      // 会被当成「无人处理的异常」。
      scheduleMicrotask(
        () => waiting.completeError(
          const AppError(AppErrorCategory.network, code: 'webdav.aborted'),
        ),
      );
    }
  }
}

/// 记录批次状态同步的局域网上传假服务。
class _BatchAwareUploadService extends _AbortableUploadService
    implements RemoteUploadBatchControl {
  final List<({String batchId, RemoteUploadBatchState state})> states = [];

  @override
  Future<void> setUploadBatchState(
    RemoteConfig cfg,
    String batchId,
    RemoteUploadBatchState state,
  ) async {
    states.add((batchId: batchId, state: state));
  }
}

const _lanRemote = RemoteConfig(
  id: 'lan1',
  name: '客厅电脑',
  kind: RemoteKind.lan,
  lan: LanRemoteConfig(fingerprint: 'fp-lan-1', alias: '客厅电脑'),
);

/// 列举（定计划）可以挂在闸门上的下载服务：验证「计划阶段被打断」。
///
/// `src` 下有两个子目录；第二个子目录的列举会挂住——此刻点暂停，计划里只有
/// 第一个子目录的文件，是一份不完整的清单。
class _GatedListDownloadService extends _DownloadService {
  static const _tree = <String, List<RemoteEntry>>{
    'src': [
      RemoteEntry(path: 'src/d1', isDirectory: true, size: 0),
      RemoteEntry(path: 'src/d2', isDirectory: true, size: 0),
    ],
    'src/d1': [RemoteEntry(path: 'src/d1/a.txt', isDirectory: false, size: 10)],
    'src/d2': [RemoteEntry(path: 'src/d2/b.txt', isDirectory: false, size: 20)],
  };

  /// 列举到 `src/d2` 时完成：此刻已经有一项进了计划。
  final Completer<void> planning = Completer<void>();

  /// 放行 `src/d2` 的列举。
  final Completer<void> listGate = Completer<void>();

  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) async {
    if (path == 'src/d2') {
      if (!planning.isCompleted) planning.complete();
      await listGate.future;
    }
    return List.of(_tree[path] ?? const []);
  }
}

void main() {
  late Directory dir;
  late _MemoryStore store;
  late _DownloadService downloader;
  late _UploadService uploader;
  late ProviderContainer container;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('qbackup_transfer_');
    // 继续 / 重试要按 remoteId 找回配置。
    await RemoteRepository(tmpRemotes()).save(_remote);
    store = _MemoryStore();
    downloader = _DownloadService();
    uploader = _UploadService();
    container = ProviderContainer(
      overrides: [
        transferTaskStoreProvider.overrideWith((ref) async => store),
        transferItemStoreProvider.overrideWith(
          (ref) async => TransferItemStore('${dir.path}/items'),
        ),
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

  TransferTasksState state() => container.read(transferTasksProvider);

  Future<void> start(String label, {String? target}) => container
      .read(transferTasksProvider.notifier)
      .startDownload(
        remote: _remote,
        entries: entries,
        targetDir: target ?? '${dir.path}/$label',
        label: label,
      );

  /// 换一份容器：上传用例要用会记录上传的假服务。
  void useUploadService() {
    container.dispose();
    container = ProviderContainer(
      overrides: [
        transferTaskStoreProvider.overrideWith((ref) async => store),
        transferItemStoreProvider.overrideWith(
          (ref) async => TransferItemStore('${dir.path}/items'),
        ),
        remoteServiceProvider.overrideWithValue(uploader),
      ],
    );
  }

  /// 造两个本地文件，返回「本地路径 → 远端路径」清单。
  Future<List<({String local, String remote})>> localFiles() async {
    final dirPath = Directory('${dir.path}/src')..createSync(recursive: true);
    final a = File('${dirPath.path}/a.txt')..writeAsStringSync('aaaaa');
    final b = File('${dirPath.path}/b.txt')..writeAsStringSync('bbbbbbbbbb');
    return [
      (local: a.path, remote: 'dst/a.txt'),
      (local: b.path, remote: 'dst/b.txt'),
    ];
  }

  test('一条下载：跑完写进列表，状态、文件数与大小都对', () async {
    await start('a.txt');
    await Future<void>.delayed(Duration.zero);

    final task = state().tasks.single;
    expect(task.label, 'a.txt');
    expect(task.kind, TransferTaskKind.download);
    expect(task.status, TransferTaskStatus.success);
    expect(task.active, isFalse);
    expect(task.totalFiles, 2);
    expect(task.doneFiles, 2);
    expect(task.doneBytes, 30);
    expect(task.finishedAt, isNotNull);
    expect(task.errorCode, isNull);
    // 记录已落盘（开始一次、结束一次）。
    expect(store.saves, greaterThanOrEqualTo(2));
    expect(store.saved.single.status, TransferTaskStatus.success);
    expect(File('${dir.path}/a.txt/a.txt').existsSync(), isTrue);
  });

  test('再下载第二条不会把第一条顶掉', () async {
    await start('a.txt');
    await start('b.txt');
    await Future<void>.delayed(Duration.zero);

    // 最新的在前，旧的仍在列表里、状态也没被改写。
    expect([for (final task in state().tasks) task.label], ['b.txt', 'a.txt']);
    expect(state().tasks[1].status, TransferTaskStatus.success);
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
      [TransferTaskStatus.running, TransferTaskStatus.running],
    );
    // 每条都有自己的实时进度。
    expect(state().progress, hasLength(2));

    downloader.gate!.complete();
    await Future.wait([first, second]);
    expect(
      [for (final task in state().tasks) task.status],
      [TransferTaskStatus.success, TransferTaskStatus.success],
    );
    expect(state().progress, isEmpty);
  });

  test('单文件失败不影响其它文件，落成「部分完成」', () async {
    downloader.failing.add('src/a.txt');
    await start('a.txt');
    await Future<void>.delayed(Duration.zero);

    final task = state().tasks.single;
    expect(task.status, TransferTaskStatus.partial);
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
        transferTaskStoreProvider.overrideWith((ref) async => store),
        remoteServiceProvider.overrideWithValue(abortable),
      ],
    );

    final running = start('a.txt');
    await abortable.started.future;
    final id = state().tasks.single.id;

    container.read(transferTasksProvider.notifier).cancel(id);
    // 只置标记的话，正在流的文件会下完才停——连接必须一起断。
    expect(state().cancelling, contains(id));
    expect(abortable.aborts, 1);
    // 连点两下不重复断连。
    container.read(transferTasksProvider.notifier).cancel(id);
    expect(abortable.aborts, 1);

    abortable.gate!.complete();
    await running;

    final task = state().tasks.single;
    expect(task.status, TransferTaskStatus.cancelled);
    expect(task.errorCode, 'run.cancelled');
    expect(state().cancelling, isEmpty);
    // 第二个文件根本没发起。
    expect(abortable.downloads, ['src/a.txt']);
  });

  test('上传：进度页里能看到这一条，跑完计数与字节都对', () async {
    useUploadService();
    final files = await localFiles();

    await container
        .read(transferTasksProvider.notifier)
        .startUpload(
          remote: _remote,
          files: files,
          targetDir: 'dst',
          label: 'a.txt',
        );
    await Future<void>.delayed(Duration.zero);

    final task = state().tasks.single;
    expect(task.kind, TransferTaskKind.upload);
    expect(task.isUpload, isTrue);
    expect(task.targetDir, 'dst');
    expect(task.status, TransferTaskStatus.success);
    expect(task.totalFiles, 2);
    expect(task.doneFiles, 2);
    // 5 + 10 字节：按字节算，而不是按文件数。
    expect(task.doneBytes, 15);
    expect(task.finishedAt, isNotNull);
    // 两个远端路径都传了，记录里也留着方向。
    expect(uploader.uploads, ['dst/a.txt', 'dst/b.txt']);
    expect(store.saved.single.kind, TransferTaskKind.upload);
  });

  test('上传过程中有实时进度（字节/文件数都在动）', () async {
    useUploadService();
    uploader.gate = Completer<void>();
    final files = await localFiles();

    final running = container
        .read(transferTasksProvider.notifier)
        .startUpload(
          remote: _remote,
          files: files,
          targetDir: 'dst',
          label: 'a.txt',
        );
    await uploader.started.future;
    final id = state().tasks.single.id;
    // 上传正在进行：进度页据此画出进度条与网速。
    for (var i = 0; i < 100 && !state().progress.containsKey(id); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final live = state().progress[id];
    expect(live, isNotNull);
    expect(live!.phase, RunPhase.transfer);
    expect(live.totalFiles, 2);
    expect(live.totalBytes, 15);
    expect(state().tasks.single.status, TransferTaskStatus.running);

    uploader.gate!.complete();
    await running;
    // 收尾后实时进度被摘掉，任务定性为成功。
    expect(state().progress, isEmpty);
    expect(state().tasks.single.status, TransferTaskStatus.success);
  });

  test('上传的文件明细：在途文件带百分比，跑完逐个记成「已上传」', () async {
    useUploadService();
    uploader.gate = Completer<void>();
    final files = await localFiles();

    final running = container
        .read(transferTasksProvider.notifier)
        .startUpload(
          remote: _remote,
          files: files,
          targetDir: 'dst',
          label: 'a.txt',
        );
    await uploader.started.future;
    final id = state().tasks.single.id;
    // 等第一个文件真的开始传：上传服务先报一次进度，然后挂在闸门上。
    for (var i = 0; i < 100; i++) {
      final view = state().files[id];
      if (view != null &&
          view.stateOf('dst/a.txt') == TransferFileState.active) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }

    // 整份清单在这儿（含已完成的项），第一个文件正在传、第二个还没开始。
    final live = state().files[id];
    expect(live, isNotNull);
    expect(
      [for (final item in live!.items) item.remote],
      ['dst/a.txt', 'dst/b.txt'],
    );
    expect(live.stateOf('dst/a.txt'), TransferFileState.active);
    expect(live.inFlightBytes('dst/a.txt'), 5);
    expect(live.stateOf('dst/b.txt'), TransferFileState.pending);

    uploader.gate!.complete();
    await running;

    // 跑完明细还留着（弹框事后能翻），两个都记成已上传、没有在途标记。
    final done = state().files[id]!;
    expect(done.stateOf('dst/a.txt'), TransferFileState.complete);
    expect(done.stateOf('dst/b.txt'), TransferFileState.complete);
    expect(done.inFlight, isEmpty);
  });

  test('下载也记文件明细：跑完每个文件都标成已完成', () async {
    final target = '${dir.path}/dl';
    await start('dl', target: target);

    final task = state().tasks.single;
    final detail = state().files[task.id];
    expect(detail, isNotNull);
    expect(
      [for (final item in detail!.items) item.remote],
      ['src/a.txt', 'src/b.txt'],
    );
    // 树里显示的是相对目标目录的本地路径。
    expect(
      [for (final item in detail.items) item.local],
      [p.join(target, 'a.txt'), p.join(target, 'b.txt')],
    );
    expect(detail.stateOf('src/a.txt'), TransferFileState.complete);
    expect(detail.stateOf('src/b.txt'), TransferFileState.complete);
    expect(detail.failed, isEmpty);
  });

  test('定时刷新只换实时进度，不动任务列表（进度页不会整页重建）', () async {
    useUploadService();
    uploader.gate = Completer<void>();
    final files = await localFiles();

    final running = container
        .read(transferTasksProvider.notifier)
        .startUpload(
          remote: _remote,
          files: files,
          targetDir: 'dst',
          label: 'a.txt',
        );
    await uploader.started.future;
    final id = state().tasks.single.id;
    for (var i = 0; i < 100 && !state().progress.containsKey(id); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final beforeTasks = state().tasks;
    final beforeProgress = state().progress[id];
    expect(beforeProgress, isNotNull);

    container.read(transferTasksProvider.notifier).refreshProgress();

    // 换的是 progress 里的那份快照，tasks 还是同一个 list 实例：
    // 进度页按 tasks 订阅，整页和列表不会被这次刷新带着重建。
    expect(identical(state().tasks, beforeTasks), isTrue);
    expect(identical(state().progress[id], beforeProgress), isFalse);
    expect(state().progress[id]!.doneBytes, beforeProgress!.doneBytes);

    uploader.gate!.complete();
    await running;
  });

  test('上传单文件失败：落成「部分完成」并带上上传错误码', () async {
    useUploadService();
    uploader.failing.add('dst/a.txt');
    final files = await localFiles();

    await container
        .read(transferTasksProvider.notifier)
        .startUpload(
          remote: _remote,
          files: files,
          targetDir: 'dst',
          label: 'a.txt',
        );
    await Future<void>.delayed(Duration.zero);

    final task = state().tasks.single;
    expect(task.status, TransferTaskStatus.partial);
    expect(task.doneFiles, 1);
    expect(task.failedFiles, 1);
    expect(task.errorCode, 'webdav.uploadFailed');
    // 底层描述要跟着落进记录：错误弹框要显示服务端返回了什么。
    expect(task.errorMessage, contains('HTTP 507'));
  });

  test('暂停上传：记下剩余文件，继续时重新走中断的那个文件', () async {
    final abortable = _AbortableUploadService()..gate = Completer<void>();
    container.dispose();
    container = ProviderContainer(
      overrides: [
        transferTaskStoreProvider.overrideWith((ref) async => store),
        remoteServiceProvider.overrideWithValue(abortable),
      ],
    );
    final files = await localFiles();

    final running = container
        .read(transferTasksProvider.notifier)
        .startUpload(
          remote: _remote,
          files: files,
          targetDir: 'dst',
          label: 'a.txt',
        );
    await abortable.started.future;
    // 假服务在 started 之后还要读一次文件大小（真实 IO）；等它把 handle
    // 交回、run 循环挂上 done 的监听，再暂停。否则断连错误先于监听出现，
    // 会被当成无人处理的异常。
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final id = state().tasks.single.id;

    container.read(transferTasksProvider.notifier).pause(id);
    // 暂停和取消一样要断连，否则正在流的大文件会一直传完。
    expect(state().pausing, contains(id));
    expect(abortable.aborts, 1);
    await running;

    final paused = state().tasks.single;
    expect(paused.status, TransferTaskStatus.paused);
    // 中断的 a.txt 和还没开始的 b.txt 都留在计划里，继续时按顺序重来
    // （下载靠 .partial 续传，上传只能整文件重传；这里只验证会重走一遍）。
    expect(
      [for (final item in paused.plan) item.remote],
      ['dst/a.txt', 'dst/b.txt'],
    );
    expect(paused.doneFiles, 0);
    // 在途的 a.txt 已报过 5 字节：暂停记录要把这部分留下来，界面进度条
    // 才不会从有进度掉回 0%。
    expect(paused.doneBytes, 5);
    expect(paused.totalBytes, 15);
    // WebDAV 的 PUT 不能续传：继续时这个中断的文件只能从头上传，界面要提示。
    expect(paused.resumeFromStart, isTrue);
    expect(paused.errorCode, isNull);
    expect(state().pausing, isEmpty);
    // 计划落盘：应用被杀掉后重启还能接着传。
    expect(store.saved.single.plan, hasLength(2));

    // 继续：两个文件都重新走一遍，a.txt 交给服务层决定是续传还是重传。
    abortable.gate = null;
    await container.read(transferTasksProvider.notifier).resume(id);

    final done = state().tasks.single;
    expect(done.status, TransferTaskStatus.success);
    expect(done.doneFiles, 2);
    expect(done.plan, isEmpty);
    // 暂停时记下的那 5 字节是「同一文件的在途部分」，续跑时不能当基数
    // 重复计入总大小。
    expect(done.doneBytes, 15);
    expect(done.totalBytes, 15);
    // 重新跑起来后提示标记要清掉。
    expect(done.resumeFromStart, isFalse);
    expect(
      abortable.uploads.where((path) => path == 'dst/a.txt'),
      hasLength(2),
    );
  });

  test('传输失败后重试：只补没完成的文件，已完成的不重传', () async {
    useUploadService();
    uploader.failing.add('dst/a.txt');
    final files = await localFiles();

    await container
        .read(transferTasksProvider.notifier)
        .startUpload(
          remote: _remote,
          files: files,
          targetDir: 'dst',
          label: 'a.txt',
        );
    await Future<void>.delayed(Duration.zero);

    final id = state().tasks.single.id;
    final failed = state().tasks.single;
    expect(failed.status, TransferTaskStatus.partial);
    expect(failed.failedFiles, 1);
    // 网络异常已自动重试过一次：a.txt 被请求了两次。
    expect(uploader.uploads.where((path) => path == 'dst/a.txt'), hasLength(2));

    uploader.failing.clear();
    await container.read(transferTasksProvider.notifier).retry(id);

    final done = state().tasks.single;
    expect(done.status, TransferTaskStatus.success);
    expect(done.doneFiles, 2);
    expect(done.plan, isEmpty);
    // b.txt 已经传完，不再重传；只补 a.txt。
    expect(uploader.uploads.where((path) => path == 'dst/b.txt'), hasLength(1));
    expect(uploader.uploads.where((path) => path == 'dst/a.txt'), hasLength(3));
  });

  test('暂停下载：已完成的不重做，继续只传剩下的', () async {
    downloader.gate = Completer<void>();
    final running = start('a.txt');
    await downloader.started.future;
    final id = state().tasks.single.id;

    // 第一个文件传完、第二个还没开始时暂停。
    container.read(transferTasksProvider.notifier).pause(id);
    downloader.gate!.complete();
    await running;

    final paused = state().tasks.single;
    expect(paused.status, TransferTaskStatus.paused);
    expect(paused.doneFiles, 1);
    // 下载靠 Range / .partial 续传，不出现「从头重传」的提示。
    expect(paused.resumeFromStart, isFalse);
    expect([for (final item in paused.plan) item.remote], ['src/b.txt']);

    // 继续：只补 b.txt，a.txt 不再下一次。
    downloader.gate = null;
    await container.read(transferTasksProvider.notifier).resume(id);

    final done = state().tasks.single;
    expect(done.status, TransferTaskStatus.success);
    expect(done.doneFiles, 2);
    expect(downloader.downloads, ['src/a.txt', 'src/b.txt']);
  });

  test('计划阶段点暂停：清单没列完，按取消处理，不留一份缺文件的剩余计划', () async {
    final lister = _GatedListDownloadService();
    container.dispose();
    container = ProviderContainer(
      overrides: [
        transferTaskStoreProvider.overrideWith((ref) async => store),
        remoteServiceProvider.overrideWithValue(lister),
      ],
    );

    final running = container
        .read(transferTasksProvider.notifier)
        .startDownload(
          remote: _remote,
          entries: const [RemoteEntry(path: 'src', isDirectory: true, size: 0)],
          targetDir: '${dir.path}/out',
          label: 'src',
        );
    // 第一个子目录已经列完，第二个子目录的列举挂住：此刻点暂停。
    await lister.planning.future;
    final id = state().tasks.single.id;
    container.read(transferTasksProvider.notifier).pause(id);
    // 计划被打断时清单不完整，没有可续的剩余项：按取消收尾，界面也给「正在取消」。
    expect(state().cancelling, contains(id));
    expect(state().pausing, isNot(contains(id)));
    lister.listGate.complete();
    await running;

    final task = state().tasks.single;
    // 不能记成「暂停 + 剩余计划」：否则继续只补 src/d1/a.txt，
    // src/d2/b.txt 被静默丢掉，整条任务还会以成功收尾。
    expect(task.status, TransferTaskStatus.cancelled);
    expect(task.paused, isFalse);
    expect(task.plan, isEmpty);
    expect(store.saved.single.plan, isEmpty);
    expect(lister.downloads, isEmpty);
    // 没有可续的计划：继续入口什么都不做。
    await container.read(transferTasksProvider.notifier).resume(id);
    expect(lister.downloads, isEmpty);
    expect(state().tasks.single.status, TransferTaskStatus.cancelled);
  });

  test('暂停局域网任务时同步 paused，取消已暂停任务时同步 cancelled', () async {
    await RemoteRepository(tmpRemotes()).save(_lanRemote);
    final abortable = _BatchAwareUploadService()..gate = Completer<void>();
    container.dispose();
    container = ProviderContainer(
      overrides: [
        transferTaskStoreProvider.overrideWith((ref) async => store),
        transferItemStoreProvider.overrideWith(
          (ref) async => TransferItemStore('${dir.path}/items'),
        ),
        remoteServiceProvider.overrideWithValue(abortable),
      ],
    );
    final files = await localFiles();

    final running = container
        .read(transferTasksProvider.notifier)
        .startUpload(
          remote: _lanRemote,
          files: files,
          targetDir: 'dst',
          label: 'a.txt',
        );
    await abortable.started.future;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final id = state().tasks.single.id;

    container.read(transferTasksProvider.notifier).pause(id);
    expect(abortable.states.map((s) => s.state), [
      RemoteUploadBatchState.paused,
    ]);
    await running;
    expect(state().tasks.single.status, TransferTaskStatus.paused);

    container.read(transferTasksProvider.notifier).cancel(id);
    for (var i = 0; i < 100 && abortable.states.length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(abortable.states.map((s) => s.state), [
      RemoteUploadBatchState.paused,
      RemoteUploadBatchState.cancelled,
    ]);
    expect(abortable.states.every((s) => s.batchId == id), isTrue);
    expect(state().tasks.single.status, TransferTaskStatus.cancelled);
  });

  test('取消正在上传的局域网任务时同步 cancelled', () async {
    await RemoteRepository(tmpRemotes()).save(_lanRemote);
    final abortable = _BatchAwareUploadService()..gate = Completer<void>();
    container.dispose();
    container = ProviderContainer(
      overrides: [
        transferTaskStoreProvider.overrideWith((ref) async => store),
        transferItemStoreProvider.overrideWith(
          (ref) async => TransferItemStore('${dir.path}/items'),
        ),
        remoteServiceProvider.overrideWithValue(abortable),
      ],
    );
    final files = await localFiles();

    final running = container
        .read(transferTasksProvider.notifier)
        .startUpload(
          remote: _lanRemote,
          files: files,
          targetDir: 'dst',
          label: 'a.txt',
        );
    await abortable.started.future;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final id = state().tasks.single.id;

    container.read(transferTasksProvider.notifier).cancel(id);
    expect(abortable.states.map((s) => s.state), [
      RemoteUploadBatchState.cancelled,
    ]);
    await running;
    expect(state().tasks.single.status, TransferTaskStatus.cancelled);
  });

  test('重启后记录还在；没跑完的那条标成「已中断」', () async {
    final seeded = _MemoryStore([
      TransferTask(
        id: 'dl-2',
        label: '没跑完.txt',
        status: TransferTaskStatus.running,
        startedAt: DateTime.utc(2026, 12, 6, 10),
      ),
      TransferTask(
        id: 'dl-1',
        label: '下完的.txt',
        status: TransferTaskStatus.success,
        startedAt: DateTime.utc(2026, 12, 5, 10),
        finishedAt: DateTime.utc(2026, 12, 5, 10, 1),
        totalFiles: 2,
        doneFiles: 2,
      ),
    ]);
    final own = ProviderContainer(
      overrides: [
        transferTaskStoreProvider.overrideWith((ref) async => seeded),
        remoteServiceProvider.overrideWithValue(downloader),
      ],
    );
    addTearDown(own.dispose);

    // 读取是异步的：等列表落地。
    for (var i = 0; i < 100 && !own.read(transferTasksProvider).loaded; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }

    final tasks = own.read(transferTasksProvider).tasks;
    expect([for (final task in tasks) task.label], ['没跑完.txt', '下完的.txt']);
    expect(tasks.first.status, TransferTaskStatus.interrupted);
    expect(tasks.last.status, TransferTaskStatus.success);
    expect(tasks.last.doneFiles, 2);
  });

  test('导出任务排队串行执行：同一时刻只跑一条，完成后回调调用方', () async {
    downloader.gate = Completer<void>();
    final firstSettled = Completer<bool>();
    final secondSettled = Completer<bool>();
    final notifier = container.read(transferTasksProvider.notifier);

    final firstId = await notifier.enqueueExportDownload(
      remote: _remote,
      entries: const [
        RemoteEntry(path: 'src/a.txt', isDirectory: false, size: 10),
      ],
      targetDir: '${dir.path}/export1',
      label: 'a.txt',
      dedupeKey: 'k1',
      onSettled: (_, ok) {
        if (!firstSettled.isCompleted) firstSettled.complete(ok);
      },
    );
    final secondId = await notifier.enqueueExportDownload(
      remote: _remote,
      entries: const [
        RemoteEntry(path: 'src/b.txt', isDirectory: false, size: 20),
      ],
      targetDir: '${dir.path}/export2',
      label: 'b.txt',
      dedupeKey: 'k2',
      onSettled: (_, ok) {
        if (!secondSettled.isCompleted) secondSettled.complete(ok);
      },
    );
    await Future<void>.delayed(Duration.zero);
    await downloader.started.future.timeout(const Duration(seconds: 2));

    expect(state().tasks, hasLength(2));
    var byId = {for (final task in state().tasks) task.id: task};
    expect(byId[firstId]!.status, TransferTaskStatus.running);
    expect(byId[secondId]!.status, TransferTaskStatus.queued);
    // 第二条还没开始：只下载了第一条的文件。
    expect(downloader.downloads, ['src/a.txt']);

    downloader.gate!.complete();
    expect(
      await firstSettled.future.timeout(const Duration(seconds: 2)),
      isTrue,
    );
    expect(
      await secondSettled.future.timeout(const Duration(seconds: 2)),
      isTrue,
    );
    await Future<void>.delayed(Duration.zero);

    byId = {for (final task in state().tasks) task.id: task};
    expect(byId[firstId]!.status, TransferTaskStatus.success);
    expect(byId[secondId]!.status, TransferTaskStatus.success);
    expect(downloader.downloads, ['src/a.txt', 'src/b.txt']);
  });

  test('相同去重键的导出任务复用同一条任务，不重复下载', () async {
    downloader.gate = Completer<void>();
    final calls = <String>[];
    final settled = Completer<bool>();
    final notifier = container.read(transferTasksProvider.notifier);
    const entries = [
      RemoteEntry(path: 'src/a.txt', isDirectory: false, size: 10),
    ];

    final firstId = await notifier.enqueueExportDownload(
      remote: _remote,
      entries: entries,
      targetDir: '${dir.path}/export',
      label: 'a.txt',
      dedupeKey: 'same',
      onSettled: (_, _) => calls.add('first'),
    );
    final secondId = await notifier.enqueueExportDownload(
      remote: _remote,
      entries: entries,
      targetDir: '${dir.path}/export',
      label: 'a.txt',
      dedupeKey: 'same',
      onSettled: (_, ok) {
        calls.add('second');
        if (!settled.isCompleted) settled.complete(ok);
      },
    );
    expect(secondId, firstId);
    expect(state().tasks, hasLength(1));

    await Future<void>.delayed(Duration.zero);
    downloader.gate!.complete();
    expect(await settled.future.timeout(const Duration(seconds: 2)), isTrue);
    expect(calls, ['second']);
    expect(downloader.downloads, ['src/a.txt']);
    expect(state().tasks.single.status, TransferTaskStatus.success);
  });

  test('取消排队中的导出任务：不下载、记已取消，不影响正在跑的那条', () async {
    downloader.gate = Completer<void>();
    final notifier = container.read(transferTasksProvider.notifier);
    final firstId = await notifier.enqueueExportDownload(
      remote: _remote,
      entries: const [
        RemoteEntry(path: 'src/a.txt', isDirectory: false, size: 10),
      ],
      targetDir: '${dir.path}/export1',
      label: 'a.txt',
      dedupeKey: 'k1',
      onSettled: (_, _) {},
    );
    final secondId = await notifier.enqueueExportDownload(
      remote: _remote,
      entries: const [
        RemoteEntry(path: 'src/b.txt', isDirectory: false, size: 20),
      ],
      targetDir: '${dir.path}/export2',
      label: 'b.txt',
      dedupeKey: 'k2',
      onSettled: (_, _) {},
    );
    await Future<void>.delayed(Duration.zero);
    expect(
      state().tasks.firstWhere((task) => task.id == secondId).status,
      TransferTaskStatus.queued,
    );

    notifier.cancel(secondId);
    for (var i = 0; i < 100; i++) {
      final second = state().tasks.firstWhere((task) => task.id == secondId);
      if (second.status == TransferTaskStatus.cancelled) break;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(
      state().tasks.firstWhere((task) => task.id == secondId).status,
      TransferTaskStatus.cancelled,
    );

    downloader.gate!.complete();
    for (var i = 0; i < 100; i++) {
      final first = state().tasks.firstWhere((task) => task.id == firstId);
      if (first.status == TransferTaskStatus.success) break;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(
      state().tasks.firstWhere((task) => task.id == firstId).status,
      TransferTaskStatus.success,
    );
    expect(downloader.downloads, ['src/a.txt']);
  });
}
