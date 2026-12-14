import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/archive/archive_engine.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_capabilities.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/planning/compress_planner.dart';
import 'package:qbackup/domain/run/compress_run.dart';
import 'package:qbackup/domain/scanning/local_scanner.dart';
import 'package:qbackup/domain/services/remote_service.dart';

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
  final List<String> mkdirs = [];
  String? failUploadContaining;

  @override
  Future<RemoteCapabilities> capabilities(RemoteConfig cfg) async =>
      RemoteCapabilities.unknown;

  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) async =>
      List.of(tree[path] ?? const []);

  @override
  Future<void> mkdir(RemoteConfig cfg, String path) async => mkdirs.add(path);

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
    (tree[remotePath.substring(0, remotePath.lastIndexOf('/'))] ??= []).add(
      RemoteEntry(path: remotePath, isDirectory: false),
    );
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

Task _task({
  required String localPath,
  SyncDirection direction = SyncDirection.localToRemoteSync,
}) => Task(
  id: 't1',
  name: '照片备份',
  direction: direction,
  mode: TransferMode.compress,
  local: LocalRoot.path(localPath),
  remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
);

void main() {
  late Directory root;
  late Directory localDir;
  late Directory outputDir;
  late _FakeRemote remote;
  late CompressRunService service;
  late MemoryCompressSnapshotStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('compress_run');
    localDir = Directory('${root.path}/local');
    outputDir = Directory('${root.path}/out');
    await localDir.create(recursive: true);
    await outputDir.create(recursive: true);
    await File('${localDir.path}/Camera/2024/a.jpg')
        .create(recursive: true)
        .then((f) => f.writeAsString('photo-data' * 20));
    await File('${localDir.path}/Camera/WhatsApp/chat.txt')
        .create(recursive: true)
        .then((f) => f.writeAsString('chat' * 30));
    await File('${localDir.path}/Docs/report.txt')
        .create(recursive: true)
        .then((f) => f.writeAsString('report' * 40));

    remote = _FakeRemote();
    store = MemoryCompressSnapshotStore();
    service = CompressRunService(
      engine: DartArchiveEngine(useIsolate: false),
      store: store,
      scanner: const LocalScanner(),
      planner: const CompressPlanner(),
    );
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  CompressConfig config({List<RootSelection>? roots, PasswordSpec? password}) =>
      CompressConfig(
        outputPath: outputDir.path,
        roots:
            roots ??
            const [
              RootSelection(relPath: 'Camera'),
              RootSelection(relPath: 'Docs'),
            ],
        highFreq: const HighFreqSpec(paths: ['Camera/WhatsApp']),
        password: password,
      );

  Future<CompressRunResult> run({
    required CompressConfig cfg,
    Task? task,
    String? password,
    SyncDirection direction = SyncDirection.localToRemoteSync,
  }) => service.run(
    task: task ?? _task(localPath: localDir.path, direction: direction),
    config: cfg,
    service: remote,
    remote: _remote,
    remotePath: 'backup',
    password: password,
    delete: (cfg, path) async => remote.deletes.add(path),
  );

  test('首次运行压缩并上传全部选中根的产物', () async {
    final result = await run(cfg: config());

    expect(result.plan.artifacts.map((a) => a.artifactName).toSet(), {
      'Camera.zip',
      'Camera_hot.zip',
      'Docs.zip',
    });
    expect(result.uploaded.toSet(), {
      'Camera.zip',
      'Camera_hot.zip',
      'Docs.zip',
    });
    // 远端实际收到的路径带任务远端目录前缀。
    expect(remote.uploads.toSet(), {
      'backup/Camera.zip',
      'backup/Camera_hot.zip',
      'backup/Docs.zip',
    });
    expect(result.failed, isEmpty);
    expect(result.uploadedBytes, greaterThan(0));
    // 产物确实落在输出目录。
    expect(File('${outputDir.path}/Camera.zip').existsSync(), isTrue);
    // 清单已持久化，供下次判定脏根。
    final snapshot = await store.load('t1');
    expect(snapshot, isNotNull);
    expect(snapshot!.artifacts.keys.toSet(), {
      'Camera.zip',
      'Camera_hot.zip',
      'Docs.zip',
    });
    expect(snapshot.artifacts['Camera.zip']!.sha256, isNotNull);
  });

  test('内容未变时第二次运行不再上传', () async {
    await run(cfg: config());
    final uploadsAfterFirst = remote.uploads.length;

    final second = await run(cfg: config());

    expect(second.uploaded, isEmpty);
    expect(second.skipped, 3);
    expect(remote.uploads.length, uploadsAfterFirst);
  });

  test('只有普通集合变化时只重建对应 zip', () async {
    await run(cfg: config());
    remote.uploads.clear();

    await File('${localDir.path}/Camera/2024/a.jpg')
        .writeAsString('changed-content' * 30);
    final result = await run(cfg: config());

    expect(result.uploaded, ['Camera.zip']);
    expect(result.plan.artifacts.single.artifactName, 'Camera.zip');
    expect(result.skipped, 2);
  });

  test('未选中的根不压缩不传输，同步模式清理其历史产物', () async {
    await run(cfg: config());
    remote.uploads.clear();

    final result = await run(
      cfg: config(roots: const [RootSelection(relPath: 'Camera')]),
    );

    expect(result.plan.staleArtifacts, ['Docs.zip']);
    expect(result.deleted, ['Docs.zip']);
    expect(remote.uploads.where((p) => p.contains('Docs')), isEmpty);
  });

  test('复制模式保留旧产物', () async {
    await run(cfg: config());
    remote.deletes.clear();

    final result = await run(
      cfg: config(roots: const [RootSelection(relPath: 'Camera')]),
      direction: SyncDirection.localToRemoteCopy,
    );

    expect(result.plan.staleArtifacts, ['Docs.zip']);
    expect(result.deleted, isEmpty);
    expect(remote.deletes, isEmpty);
  });

  test('加密任务缺少口令时拒绝执行', () async {
    final cfg = config(
      roots: const [
        RootSelection(relPath: 'Camera', encrypt: ZipEncryptScope.all),
      ],
      password: const PasswordSpec(salt: 's', hash: 'h'),
    );

    await expectLater(
      run(cfg: cfg),
      throwsA(
        isA<AppError>().having(
          (e) => e.code,
          'code',
          'compress.password.required',
        ),
      ),
    );
    expect(remote.uploads, isEmpty);
  });

  test('带口令时产物可被口令校验打开', () async {
    final cfg = config(
      roots: const [
        RootSelection(relPath: 'Camera', encrypt: ZipEncryptScope.all),
      ],
      password: const PasswordSpec(salt: 's', hash: 'h'),
    );
    final result = await run(cfg: cfg, password: 'secret');

    expect(result.failed, isEmpty);
    final zipPath = '${outputDir.path}/Camera_enc.zip';
    expect(File(zipPath).existsSync(), isTrue);
    expect(
      await DartArchiveEngine(useIsolate: false)
          .test(zipPath, password: 'secret'),
      isTrue,
    );
  });

  test('单个产物上传失败不阻塞其它产物', () async {
    remote.failUploadContaining = 'Docs.zip';

    final result = await run(cfg: config());

    expect(result.failed, ['Docs.zip']);
    expect(result.uploaded.toSet(), {'Camera.zip', 'Camera_hot.zip'});
    final snapshot = await store.load('t1');
    expect(snapshot!.failed, {'Docs.zip'});
    expect(snapshot.artifacts.containsKey('Docs.zip'), isFalse);
  });

  test('删除数量超过 maxDelete 时中止', () async {
    await run(cfg: config());
    final task = Task(
      id: 't1',
      name: '照片备份',
      direction: SyncDirection.localToRemoteSync,
      mode: TransferMode.compress,
      local: LocalRoot.path(localDir.path),
      remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
      createdAt: DateTime.utc(2026, 12, 1),
      updatedAt: DateTime.utc(2026, 12, 1),
      maxDelete: 0,
    );

    await expectLater(
      run(
        cfg: config(roots: const [RootSelection(relPath: 'Camera')]),
        task: task,
      ),
      throwsA(isA<AppError>().having((e) => e.code, 'code', 'run.maxDelete')),
    );
  });

  test('空文件夹也压出包，且第二轮不再重建', () async {
    await Directory('${localDir.path}/Empty').create();
    const roots = [
      RootSelection(relPath: 'Camera'),
      RootSelection(relPath: 'Docs'),
      RootSelection(relPath: 'Empty'),
    ];

    final first = await run(cfg: config(roots: roots));

    expect(first.failed, isEmpty);
    expect(
      first.plan.artifacts.map((a) => a.artifactName),
      contains('Empty.zip'),
    );
    expect(File('${outputDir.path}/Empty.zip').existsSync(), isTrue);
    // 清单里不该记入那个目录条目：记进去下一轮就会被当成「文件被删」。
    final snapshot = await store.load('t1');
    expect(snapshot!.artifacts['Empty.zip']!.files, isEmpty);

    remote.uploads.clear();
    final second = await run(cfg: config(roots: roots));
    expect(second.uploaded, isEmpty);
    expect(second.failed, isEmpty);
  });

  test('取消勾选的根：旧包进待清理并从远端删除', () async {
    await run(cfg: config());
    remote.uploads.clear();

    final result = await run(
      cfg: config(
        roots: const [
          RootSelection(relPath: 'Camera'),
          RootSelection(relPath: 'Docs', selected: false),
        ],
      ),
    );

    // 用户主动移出 = 文件夹被删了：Docs.zip 要清掉，其余产物不动。
    expect(result.plan.staleArtifacts, ['Docs.zip']);
    expect(result.deleted, ['Docs.zip']);
    expect(remote.deletes, ['backup/Docs.zip']);
    expect(result.uploaded, isEmpty);
  });

  test('勾选白名单：没勾的一级文件夹不产包', () async {
    final result = await run(
      cfg: CompressConfig(
        outputPath: outputDir.path,
        roots: const [
          RootSelection(relPath: 'Camera'),
          RootSelection(relPath: 'Docs', selected: false),
        ],
        onlySelected: true,
        selectedItems: const {'Camera'},
      ),
    );

    expect(result.plan.artifacts.map((a) => a.artifactName).toSet(), {
      'Camera.zip',
    });
    expect(result.uploaded, ['Camera.zip']);
  });

  test('根目录散文件复制到保存目录，源删了副本跟着清', () async {
    await File('${localDir.path}/note.txt').writeAsString('hello');
    final copy = File('${outputDir.path}/note.txt');

    final first = await run(cfg: config());
    expect(first.copied, ['note.txt']);
    expect(first.copiedBytes, 'hello'.length);
    expect(copy.readAsStringSync(), 'hello');

    // 内容没变：第二轮不该再复制一遍。
    final second = await run(cfg: config());
    expect(second.copied, isEmpty);
    expect(second.failed, isEmpty);

    // 源文件删掉：保存目录里的副本也不能留着。
    await File('${localDir.path}/note.txt').delete();
    final third = await run(cfg: config());
    expect(third.copied, isEmpty);
    expect(copy.existsSync(), isFalse);
  });
}
