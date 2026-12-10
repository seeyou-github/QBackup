import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/archive/archive_engine.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/data/repos/run_repository.dart';
import 'package:qbackup/data/repos/task_repository.dart';
import 'package:qbackup/data/services/compress_run_coordinator.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_capabilities.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/planning/compress_planner.dart';
import 'package:qbackup/domain/run/compress_run.dart';
import 'package:qbackup/domain/run/progress.dart';
import 'package:qbackup/domain/scanning/local_scanner.dart';
import 'package:qbackup/domain/services/remote_service.dart';

import '../../support/tmp_config.dart';

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(url: 'https://nas.local/dav'),
);

class _FakeRemote implements RemoteService {
  final Map<String, List<RemoteEntry>> tree = {};
  final List<String> uploads = [];
  final List<String> deletes = [];
  String? failUploadContaining;

  @override
  Future<RemoteCapabilities> capabilities(RemoteConfig cfg) async =>
      RemoteCapabilities.unknown;

  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) async =>
      List.of(tree[path] ?? const []);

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
  }) async {
    if (failUploadContaining != null &&
        remotePath.contains(failUploadContaining!)) {
      throw const AppError(AppErrorCategory.network, code: 'upload.failed');
    }
    uploads.add(remotePath);
    return TransferHandle(
      remotePath: remotePath,
      localPath: localPath,
      done: Future.value(),
    );
  }

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async => TransferHandle(
    remotePath: remotePath,
    localPath: localPath,
    done: Future.value(),
  );
}

void main() {
  late Directory root;
  late Directory localDir;
  late Directory outputDir;
  late _FakeRemote remote;
  late RunRepository runs;
  late MemoryCompressSnapshotStore store;
  late CompressRunCoordinator coordinator;

  CompressConfig config({List<RootSelection>? roots}) => CompressConfig(
    outputPath: outputDir.path,
    roots:
        roots ??
        const [
          RootSelection(relPath: 'Camera'),
          RootSelection(relPath: 'Docs'),
        ],
  );

  Task task({List<RootSelection>? roots}) => Task(
    id: 't1',
    name: '照片备份',
    direction: SyncDirection.localToRemoteSync,
    mode: TransferMode.compress,
    local: LocalRoot.path(localDir.path),
    remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
    compress: config(roots: roots),
    createdAt: DateTime.utc(2026, 12, 1),
    updatedAt: DateTime.utc(2026, 12, 1),
  );

  setUp(() async {
    await resetTmpConfig();
    root = await Directory.systemTemp.createTemp('compress_coordinator');
    localDir = Directory('${root.path}/local');
    outputDir = Directory('${root.path}/out');
    await localDir.create(recursive: true);
    await outputDir.create(recursive: true);
    await File('${localDir.path}/Camera/2024/a.jpg')
        .create(recursive: true)
        .then((f) => f.writeAsString('photo-data' * 40));
    await File('${localDir.path}/Camera/notes.txt')
        .create(recursive: true)
        .then((f) => f.writeAsString('notes' * 20));
    await File('${localDir.path}/Docs/report.txt')
        .create(recursive: true)
        .then((f) => f.writeAsString('report' * 30));

    remote = _FakeRemote();
    store = MemoryCompressSnapshotStore();
    runs = RunRepository.inDirectory(await tmpRunDirectory());
    addTearDown(runs.dispose);
    await RemoteRepository(tmpRemotes()).save(_remote);
    // runs.task_id 有外键约束，先落任务行。
    await TaskRepository(tmpTasks()).insert(task());
    coordinator = CompressRunCoordinator(
      compress: CompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: store,
        scanner: const LocalScanner(),
        planner: const CompressPlanner(),
      ),
      service: remote,
      remotes: RemoteRepository(tmpRemotes()),
      runs: runs,
      delete: (cfg, path) async => remote.deletes.add(path),
      clock: () => DateTime.utc(2026, 12, 2, 10),
      idFactory: () => 'run-1',
    );
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('首次运行：状态机走完 compress→transfer，进度单调收尾到 100%', () async {
    final phases = <RunPhase>[];
    final progress = <RunProgress>[];
    final queueStarts = <String>[];

    final record = await coordinator.run(
      task(),
      password: null,
      onPhase: phases.add,
      onRunProgress: progress.add,
      onArtifactStart: (name, files, bytes) => queueStarts.add(name),
    );

    expect(record.status, RunStatus.success);
    expect(record.phase, RunPhase.finalize);
    expect(record.finishedAt, isNotNull);
    // 2 个根共 3 个文件。
    expect(record.plannedFiles, 3);
    expect(record.doneFiles, 3);
    expect(record.doneBytes, greaterThan(0));
    expect(record.error, isNull);

    expect(phases, [
      RunPhase.preflight,
      RunPhase.scan,
      RunPhase.plan,
      RunPhase.compress,
      RunPhase.transfer,
      RunPhase.finalize,
    ]);
    expect(queueStarts, ['Camera.zip', 'Docs.zip']);
    expect(remote.uploads, hasLength(2));

    // 进度单调不减，且最终到 1。
    var last = -1.0;
    for (final item in progress) {
      expect(item.fraction, greaterThanOrEqualTo(last - 1e-9));
      last = item.fraction;
    }
    expect(progress.last.fraction, 1);

    // 压缩阶段不超过 35%，传输阶段从 35% 起算。
    final compressFractions = [
      for (final item in progress)
        if (item.phase == RunPhase.compress) item.fraction,
    ];
    expect(compressFractions, isNotEmpty);
    expect(
      compressFractions.every((f) => f <= compressPhaseWeight + 1e-9),
      isTrue,
    );
    final transferFractions = [
      for (final item in progress)
        if (item.phase == RunPhase.transfer) item.fraction,
    ];
    expect(transferFractions.any((f) => f >= compressPhaseWeight), isTrue);

    // 记录落库。
    final saved = await runs.find('run-1');
    expect(saved?.status, RunStatus.success);
    expect(saved?.doneFiles, 3);
  });

  test('内容未变时第二次运行直接收尾，不上传', () async {
    await coordinator.run(task());
    remote.uploads.clear();
    final phases = <RunPhase>[];

    final record = await coordinator.run(task(), onPhase: phases.add);

    expect(record.status, RunStatus.success);
    expect(record.skippedFiles, 2);
    expect(record.plannedFiles, 0);
    expect(remote.uploads, isEmpty);
    expect(phases.contains(RunPhase.compress), isFalse);
  });

  test('同步模式清理不再产出的旧产物并计入 deletedFiles', () async {
    await coordinator.run(task());
    remote.deletes.clear();
    remote.uploads.clear();

    final narrowed = task(roots: const [RootSelection(relPath: 'Camera')]);
    final record = await coordinator.run(narrowed, runId: 'run-2');

    expect(record.status, RunStatus.success);
    expect(record.deletedFiles, 1);
    expect(remote.deletes.single, endsWith('Docs.zip'));
    // 内容都没变：不重建任何 zip，只清理 Docs 的旧产物。
    expect(remote.uploads, isEmpty);
  });

  test('单产物上传失败记为 partial 并保留错误码', () async {
    remote.failUploadContaining = 'Docs.zip';

    final record = await coordinator.run(task());

    expect(record.status, RunStatus.partial);
    expect(record.error, isNotNull);
    expect(record.error!.code, isNotEmpty);
    expect(remote.uploads, hasLength(1));
  });

  test('压缩阶段取消：状态为 cancelled 且记录落库', () async {
    var cancelled = false;
    final future = coordinator.run(
      task(),
      runId: 'run-cancel',
      onRunProgress: (progress) {
        if (!cancelled && progress.phase == RunPhase.compress) {
          cancelled = true;
          coordinator.cancel('run-cancel');
        }
      },
    );

    await expectLater(
      future,
      throwsA(
        isA<AppError>().having(
          (error) => error.category,
          'category',
          AppErrorCategory.cancelled,
        ),
      ),
    );
    final saved = await runs.find('run-cancel');
    expect(saved?.status, RunStatus.cancelled);
  });
}
