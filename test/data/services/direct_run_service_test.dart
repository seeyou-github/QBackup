import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/app_paths.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/core/security/local_field_codec.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/data/repos/run_repository.dart';
import 'package:qbackup/data/repos/task_repository.dart';
import 'package:qbackup/data/services/direct_run_service.dart';
import 'package:qbackup/data/verify/sync_snapshot.dart';
import 'package:qbackup/data/verify/sync_snapshot_locator.dart';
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
import '../../support/tmp_config.dart';

class _TrackingService extends FakeRemoteService implements RemoteTempCleaner {
  final List<String> uploads = [];

  /// 已写入远端的字节，供清单读取/合并用例断言。
  final Map<String, List<int>> files = {};
  final List<String> cleanupCalls = [];
  AppError? uploadError;
  AppError? downloadError;

  @override
  Future<void> cleanupTemp(RemoteConfig cfg, String path) async {
    cleanupCalls.add(path);
  }

  /// 只让指定远端路径的上传失败（`uploadError` 是全量失败）。
  final Set<String> uploadFailures = {};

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
    if (uploadFailures.contains(remotePath)) {
      throw const AppError(AppErrorCategory.network, code: 'net.reset');
    }
    uploads.add(remotePath);
    files[remotePath] = await File(localPath).readAsBytes();
    // 模拟真实服务：文件传完时回报该文件的累计字节。
    onProgress?.call(files[remotePath]!.length);
    return super.upload(cfg, localPath, remotePath);
  }

  /// 上传会改变远端目录，`list` 必须跟着变——否则「第二次运行读回远端」
  /// 的用例看到的是空目录，会把每个文件都判成「新增」。
  ///
  /// `.qbackup/` 由扫描器统一排除，这里也跳过，免得快照文件混进断言。
  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) async {
    final seeded = await super.list(cfg, path);
    final prefix = path.isEmpty ? '' : '$path/';
    final derived = <RemoteEntry>[];
    for (final remotePath in files.keys) {
      if (!remotePath.startsWith(prefix)) continue;
      final rest = remotePath.substring(prefix.length);
      if (rest.isEmpty) continue;
      if (rest.startsWith('.qbackup/')) continue;
      final slash = rest.indexOf('/');
      if (slash < 0) {
        derived.add(
          RemoteEntry(
            path: remotePath,
            isDirectory: false,
            size: files[remotePath]!.length,
          ),
        );
      } else {
        final dir = '$prefix${rest.substring(0, slash)}';
        derived.add(RemoteEntry(path: dir, isDirectory: true));
      }
    }
    // 同一个路径可能既有 seed 又有上传记录：以 seed 为准，避免重复条目。
    final known = {for (final entry in seeded) entry.path};
    return [
      ...seeded,
      for (final entry in derived)
        if (!known.contains(entry.path)) entry,
    ];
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

/// 会真搬家的假远端：`MOVE` 直接把 `files` 里的键改名，垃圾箱用例才能断言
/// 「挪过去了」而不是只看调用参数。
class _MoverService extends _TrackingService implements RemoteFileMover {
  final List<({String from, String to})> moves = [];

  @override
  Future<void> move(RemoteConfig cfg, String from, String to) async {
    moves.add((from: from, to: to));
    final affected = [
      for (final key in files.keys.toList())
        if (key == from || key.startsWith('$from/')) key,
    ];
    for (final key in affected) {
      final value = files.remove(key)!;
      files[key == from ? to : '$to${key.substring(from.length)}'] = value;
    }
  }
}

/// 快照改为本地文件：`AppData/config/Sync/远程_NAS_backup.json`。
const snapshotTarget = SyncSnapshotTarget(
  kind: 'webdav',
  name: 'NAS',
  path: 'backup',
);

/// 一个明显早于本地文件的时间，保证判定走「size 相同、mtime 不同」那一支。
final staleMtime = DateTime.utc(2020, 1, 1).toIso8601String();

String md5OfText(String text) => md5.convert(text.codeUnits).toString();

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(
    url: 'https://nas.example.com/dav/',
    username: 'alice',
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
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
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
  ChecksumPolicy checksum = ChecksumPolicy.md5,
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
  late RemoteRepository remotes;
  late TaskRepository tasks;
  late RunRepository runs;
  late _TrackingService service;
  late List<String> deletes;
  late DirectRunService runner;
  late Directory dir;
  late Directory syncDir;

  setUp(() async {
    await resetTmpConfig();
    remotes = RemoteRepository(tmpRemotes());
    tasks = TaskRepository(tmpTasks());
    runs = RunRepository.inDirectory(await tmpRunDirectory());
    addTearDown(runs.dispose);
    service = _TrackingService();
    deletes = [];
    await remotes.save(_remote);
    syncDir = await AppPaths.syncSnapshots();
    if (await syncDir.exists()) {
      await syncDir.delete(recursive: true);
      await syncDir.create(recursive: true);
    }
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
  });

  Future<void> write(String name, String content) async {
    final file = File('${dir.path}/$name');
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
  }

  File snapshotFile() => SyncSnapshotLocator(syncDir).fileFor(snapshotTarget);

  /// 预置「上次同步的记账」：直接写本地快照文件。
  ///
  /// 目标端有文件却没有快照时，运行会按三态判定直接报 snapshot.missing——宁可
  /// 停下，也不把远端文件全判成「多余」删掉。所以凡是操作「远端已有内容」的
  /// 用例，都得先摆好这份记账。
  void seedSnapshot(Map<String, SyncEntry> files) {
    final file = snapshotFile();
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      SyncSnapshot(
        generatedAt: DateTime.utc(2026, 11, 1),
        files: files,
        target: snapshotTarget,
      ).encodeJson(),
    );
  }

  SyncSnapshot? savedSnapshot() {
    final file = snapshotFile();
    if (!file.existsSync()) return null;
    return SyncSnapshot.decodeJson(file.readAsBytesSync());
  }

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

  test('本地与快照一致：不拉远端列表也不传输（快路径）', () async {
    await write('a.txt', 'abc');
    await runner.run(_task(dir.path));
    service.uploads.clear();
    service.listCalls.clear();

    final record = await runner.run(_task(dir.path));

    expect(record.status, RunStatus.success);
    expect(record.doneFiles, 0);
    // 关键：本地没变，连远端列表都不拉。
    expect(service.listCalls, isEmpty);
    expect(service.payloads, isEmpty);
  });

  test('局域网目标不走快路径：接收端文件被删后仍能检测并重新上传', () async {
    final lanRemote = RemoteConfig(
      id: 'lan1',
      name: '客厅电脑',
      kind: RemoteKind.lan,
      lan: LanRemoteConfig(
        fingerprint: 'fp-lan-1',
        alias: '客厅电脑',
        pairingCodeSealed: sealField('123456'),
      ),
    );
    await remotes.save(lanRemote);
    final task = _task(dir.path).copyWith(
      remote: const LanTarget(deviceId: 'lan1', path: 'backup'),
    );
    await write('a.txt', 'abc');

    final first = await runner.run(task);
    expect(first.status, RunStatus.success);
    expect(service.payloads, ['backup/a.txt']);

    // 模拟用户直接删掉接收端文件：发送端本地完全没有变化。
    service.files.remove('backup/a.txt');
    service.uploads.clear();
    service.listCalls.clear();

    final second = await runner.run(task);

    expect(second.status, RunStatus.success);
    // 局域网目标不能因为本地没变就跳过接收端列表。
    expect(service.listCalls, isNotEmpty);
    expect(service.payloads, ['backup/a.txt']);
  });

  test('局域网任务开始前清理目标远端路径内的临时目录', () async {
    final lanRemote = RemoteConfig(
      id: 'lan1',
      name: '客厅电脑',
      kind: RemoteKind.lan,
      lan: LanRemoteConfig(
        fingerprint: 'fp-lan-1',
        alias: '客厅电脑',
        pairingCodeSealed: sealField('123456'),
      ),
    );
    await remotes.save(lanRemote);
    final task = _task(dir.path).copyWith(
      remote: const LanTarget(deviceId: 'lan1', path: 'backup'),
    );
    await write('a.txt', 'abc');
    service.cleanupCalls.clear();

    final record = await runner.run(task);

    expect(record.status, RunStatus.success);
    expect(service.cleanupCalls, ['backup']);
    expect(service.payloads, ['backup/a.txt']);
  });

  test('快照条目没有摘要且非接管：不走快路径，保守重传补摘要', () async {
    await write('a.txt', 'abc');
    final mtime = File('${dir.path}/a.txt')
        .lastModifiedSync()
        .toUtc()
        .toIso8601String();
    seedSnapshot({'a.txt': SyncEntry(size: 3, mtime: mtime)});
    service.uploads.clear();
    service.listCalls.clear();

    final record = await runner.run(_task(dir.path));

    expect(record.status, RunStatus.success);
    // 不可信条目不能当「未变」：必须拉远端列表并重新上传一次。
    expect(service.listCalls, isNotEmpty);
    expect(service.payloads, ['backup/a.txt']);
    expect(savedSnapshot()!.files['a.txt']!.hasDigest, isTrue);
  });

  test('快路径发现遗留 journal：顺手合并写回并删掉便签', () async {
    await write('a.txt', 'abc');
    final mtime = File('${dir.path}/a.txt')
        .lastModifiedSync()
        .toUtc()
        .toIso8601String();
    final file = snapshotFile();
    file.parent.createSync(recursive: true);
    final journal = File('${file.path}.journal');
    journal.writeAsStringSync(
      '${jsonEncode({'t': 'put', 'path': 'a.txt', 'size': 3, 'mtime': mtime, 'md5': md5OfText('abc'), 'ts': DateTime.utc(2026, 12, 1).toIso8601String()})}\n',
    );
    service.uploads.clear();
    service.listCalls.clear();

    final record = await runner.run(_task(dir.path));

    expect(record.status, RunStatus.success);
    expect(service.listCalls, isEmpty);
    expect(service.payloads, isEmpty);
    expect(journal.existsSync(), isFalse);
    expect(savedSnapshot()!.files['a.txt']!.md5, md5OfText('abc'));
  });

  test('本地变了：重新拉远端列表并做三方比对', () async {
    await write('a.txt', 'abc');
    await runner.run(_task(dir.path));
    service.uploads.clear();
    service.listCalls.clear();

    await write('a.txt', 'abcd');
    final record = await runner.run(_task(dir.path));

    expect(record.status, RunStatus.success);
    expect(service.listCalls, isNotEmpty);
    expect(service.payloads, ['backup/a.txt']);
  });

  test('下载方向不走快路径：即便本地与快照一致也要拉远端', () async {
    await write('a.txt', 'abc');
    await runner.run(_task(dir.path));
    service.uploads.clear();
    service.listCalls.clear();

    final target = Directory('${dir.path}-download');
    await target.create(recursive: true);
    addTearDown(() async {
      if (await target.exists()) await target.delete(recursive: true);
    });
    final record = await runner.run(
      _task(target.path, direction: SyncDirection.remoteToLocalCopy),
    );

    expect(record.status, RunStatus.success);
    expect(service.listCalls, isNotEmpty);
  });

  test('换本地路径 + 换任务：复用同一份快照，不上传也不读盘', () async {
    await write('a.txt', 'abc');
    await write('sub/b.txt', 'de');
    await runner.run(_task(dir.path));
    expect(service.payloads, ['backup/a.txt', 'backup/sub/b.txt']);
    // 模拟「把目录搬到另一台电脑 / 另一个盘」：内容一模一样，mtime 是新的。
    final moved = Directory('${dir.path}-moved');
    addTearDown(() async {
      if (await moved.exists()) await moved.delete(recursive: true);
    });
    for (final entry in {'a.txt': 'abc', 'sub/b.txt': 'de'}.entries) {
      final file = File('${moved.path}/${entry.key}');
      await file.parent.create(recursive: true);
      await file.writeAsString(entry.value);
    }
    service.uploads.clear();

    // 新任务、新本地路径，远端目录不变：快照是目录级锚定的，能直接找到。
    final second = _task(moved.path).copyWith(id: 't2', name: '搬到新盘');
    final record = await runner.run(second);

    expect(record.status, RunStatus.success);
    expect(record.plannedFiles, 0);
    // 一个业务文件都不该重传；快照已经在位，连写入都不需要。
    expect(service.payloads, isEmpty);
    expect(service.uploads, isEmpty);
    expect(savedSnapshot()!.files.keys.toSet(), {'a.txt', 'sub/b.txt'});
  });

  test('同步模式删除远端多余文件', () async {
    await write('a.txt', 'x');
    service.seed('r1', 'backup', [
      const RemoteEntry(path: 'backup/old.txt', isDirectory: false, size: 9),
    ]);
    seedSnapshot(const {});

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
    seedSnapshot(const {});

    final record = await runner.run(
      _task(dir.path, direction: SyncDirection.localToRemoteCopy),
    );

    expect(record.status, RunStatus.success);
    expect(deletes, isEmpty);
  });

  test('删除数超过 max_delete 触发守卫，记录留失败', () async {
    // 本地为空且快照也为空时会走「本地没变」的快路径，不拉远端列表；
    // 这里留一条本地已不存在的记账，强制做完整三方比对。
    seedSnapshot({
      'gone.txt': SyncEntry(size: 1, mtime: staleMtime, md5: 'ff'),
    });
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

  test('暂停进行中的运行：记 paused、保留检查点，继续时只补剩下的文件', () async {
    await write('a.txt', 'aaa');
    await write('b.txt', 'bbb');
    await write('c.txt', 'ccc');
    final task = _task(dir.path, direction: SyncDirection.localToRemoteCopy);

    await expectLater(
      runner.run(
        task,
        runId: 'run-pause',
        onProgress: (progress) {
          if (progress.doneFiles == 1) runner.pause('run-pause');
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

    final paused = (await runs.find('run-pause'))!;
    // 暂停不是失败：状态 paused、没有错误摘要，已完成的那个文件留在检查点里。
    expect(paused.status, RunStatus.paused);
    expect(paused.error, isNull);
    expect((paused.checkpoint['completed'] as List), hasLength(1));
    expect(service.payloads, hasLength(1));

    // 继续：journal 已经把 a.txt 记进快照，它被判成「未变」而不是「跳过」，
    // 只补 b/c；停在半路的文件没进 journal，会从头再传一遍。
    final resumed = await runner.resume('run-pause');
    expect(resumed.status, RunStatus.success);
    expect(resumed.skippedFiles, 0);
    expect(resumed.doneFiles, 2);
    expect(service.payloads, ['backup/a.txt', 'backup/b.txt', 'backup/c.txt']);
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

  test('首次上传：写完快照，条目带 size / mtime / md5', () async {
    await write('a.txt', 'abc');

    final record = await runner.run(_task(dir.path));

    expect(record.status, RunStatus.success);
    expect(record.error, isNull);
    // 不再回读：每个文件只上传一次，外加一次快照 PUT。
    expect(
      service.uploads.where((path) => path == 'backup/a.txt'),
      hasLength(1),
    );
    expect(service.uploads.toSet(), {'backup/a.txt'});

    final saved = savedSnapshot()!;
    expect(saved.version, SyncSnapshot.currentVersion);
    expect(saved.files['a.txt']!.size, 3);
    expect(saved.files['a.txt']!.md5, md5OfText('abc'));
    expect(saved.files['a.txt']!.mtime, isNotNull);
  });

  group('快照 v3', () {
    test('合并旧条目：没写到的保留，写过的覆盖', () async {
      await write('a.txt', 'abc');
      seedSnapshot({
        'old.txt': SyncEntry(size: 7, mtime: staleMtime, md5: 'ff'),
        'a.txt': SyncEntry(size: 1, mtime: staleMtime, md5: '00'),
      });

      await runner.run(_task(dir.path));

      final saved = savedSnapshot()!;
      // 本次没写到的条目原样保留
      expect(saved.files['old.txt']!.md5, 'ff');
      // 本次写过的条目被覆盖：size 3、md5 是真实内容的摘要
      expect(saved.files['a.txt']!.size, 3);
      expect(saved.files['a.txt']!.md5, md5OfText('abc'));
    });

    test('远端已删除的文件从快照中剔除', () async {
      await write('a.txt', 'x');
      service.seed('r1', 'backup', [
        const RemoteEntry(path: 'backup/old.txt', isDirectory: false, size: 9),
      ]);
      seedSnapshot({
        'old.txt': SyncEntry(size: 9, mtime: staleMtime, md5: 'ff'),
        'a.txt': SyncEntry(size: 1, mtime: staleMtime, md5: '00'),
      });

      await runner.run(_task(dir.path));

      expect(deletes, ['backup/old.txt']);
      final saved = savedSnapshot()!;
      expect(saved.files.containsKey('old.txt'), isFalse);
      expect(saved.files.containsKey('a.txt'), isTrue);
    });

    test('快照损坏时报错停止：不传、不删、不重建', () async {
      await write('a.txt', 'abc');
      final file = snapshotFile();
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('broken payload');

      await expectLater(
        runner.run(_task(dir.path)),
        throwsA(
          isA<AppError>().having(
            (error) => error.code,
            'code',
            'snapshot.corrupt',
          ),
        ),
      );

      expect(service.payloads, isEmpty);
      expect(deletes, isEmpty);
      // 损坏的快照不能被空快照覆盖：那会让下次运行把远端文件全判成多余。
      expect(file.readAsStringSync(), 'broken payload');
    });

    test('快照版本不认识时同样报错，绝不按空快照继续', () async {
      await write('a.txt', 'abc');
      final file = snapshotFile();
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('{"version": 99, "files": {}}');

      await expectLater(
        runner.run(_task(dir.path)),
        throwsA(
          isA<AppError>().having(
            (error) => error.code,
            'code',
            'snapshot.corrupt',
          ),
        ),
      );

      expect(service.payloads, isEmpty);
    });

    test('远端有文件却没有快照：报 snapshot.missing，一个字节都不动', () async {
      await write('a.txt', 'abc');
      service.seed('r1', 'backup', [
        const RemoteEntry(
          path: 'backup/stranger.txt',
          isDirectory: false,
          size: 4,
        ),
      ]);

      await expectLater(
        runner.run(_task(dir.path)),
        throwsA(
          isA<AppError>().having(
            (error) => error.code,
            'code',
            'snapshot.missing',
          ),
        ),
      );

      expect(service.payloads, isEmpty);
      expect(deletes, isEmpty);
    });

    test('补写快照：只重写本地文件，不动业务文件', () async {
      await write('a.txt', 'abc');
      final task = _task(dir.path);
      final record = await runner.run(task);
      expect(record.status, RunStatus.success);

      // 模拟「文件都传完了，快照没写进去」：删掉本地快照文件。
      snapshotFile().deleteSync();
      service.uploads.clear();

      final error = await runner.rewriteManifest(task, record.id);

      expect(error, isNull);
      // 只补快照，业务文件一个都不该重传。
      expect(service.uploads, isEmpty);
      expect(service.payloads, isEmpty);
      final saved = savedSnapshot()!;
      expect(saved.files.keys, ['a.txt']);
      expect(saved.files['a.txt']!.size, 3);
    });

    test('补写快照仍失败时返回 integrity.manifest', () async {
      await write('a.txt', 'abc');
      final task = _task(dir.path);
      final record = await runner.run(task);
      snapshotFile().deleteSync();
      // 用同名目录占住快照路径：临时文件写完后 rename 必然失败。
      final blocker = Directory(snapshotFile().path);
      await blocker.create(recursive: true);

      final error = await runner.rewriteManifest(task, record.id);

      expect(error!.code, 'integrity.manifest');
      expect(savedSnapshot(), isNull);
    });

    test('补写按运行明细重建；已被改过的文件不写矛盾条目', () async {
      await write('a.txt', 'abc');
      await write('b.txt', 'de');
      final task = _task(dir.path);
      final record = await runner.run(task);
      snapshotFile().deleteSync();
      service.uploads.clear();

      // 运行结束后把本地文件改掉：补写用的是运行记录里的 size（3 字节），
      // 而磁盘上已经是 15 字节。此时算出的摘要与记录的 size 不匹配，
      // 写进去会让下次判定彻底失效——必须跳过这条。
      await write('a.txt', 'changed-content');

      final error = await runner.rewriteManifest(task, record.id);

      expect(error, isNull);
      final saved = savedSnapshot()!;
      expect(saved.files.keys.toSet(), {'b.txt'});
      expect(saved.files['b.txt']!.md5, md5OfText('de'));
    });
  });

  group('校验条目刷新', () {
    test('覆盖已有文件后按新哈希比对，不误报 integrity', () async {
      await write('a.txt', 'abc');
      final live = _LiveRemoteService();
      // 远端旧内容是 4 字节：快照记着它，本地 3 字节，触发一次替换上传
      seedSnapshot({
        'a.txt': SyncEntry(size: 4, mtime: staleMtime, md5: md5OfText('wxyz')),
      });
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

  group('下载方向', () {
    test('首轮就写快照：第二轮不再被「目标端有文件但没有快照」拦下', () async {
      final remoteMtime = DateTime.utc(2026, 11, 20, 8);
      service.seed('r1', 'backup', [
        RemoteEntry(
          path: 'backup/a.txt',
          isDirectory: false,
          size: 3,
          modified: remoteMtime,
        ),
      ]);
      service.files['backup/a.txt'] = 'abc'.codeUnits;

      final task = _task(dir.path, direction: SyncDirection.remoteToLocalSync);
      final first = await runner.run(task);

      expect(first.status, RunStatus.success);
      expect(File('${dir.path}/a.txt').readAsStringSync(), 'abc');

      // 下载方向也必须记账，否则第二轮会因为「本地有文件但没有快照」直接报
      // snapshot.missing，任务永远跑不了第二次。
      final saved = savedSnapshot()!;
      expect(saved.files.keys, ['a.txt']);
      expect(saved.files['a.txt']!.size, 3);
      expect(saved.files['a.txt']!.md5, md5OfText('abc'));
      // 条目的 mtime 记的是**源端**（远端）时间：下一轮比的就是它。
      expect(saved.files['a.txt']!.mtime, remoteMtime.toIso8601String());

      final second = await runner.run(task);

      expect(second.status, RunStatus.success);
      expect(second.error, isNull);
      expect(second.plannedFiles, 0);
    });

    test('不做内容校验：远端同大小改内容必须重新下载，不能静默跳过', () async {
      // 本地文件与快照记着的摘要一致（上一轮同步下来的）。
      await write('a.txt', 'abc');
      seedSnapshot({
        'a.txt': SyncEntry(
          size: 3,
          mtime: DateTime.utc(2026, 11, 20, 8).toIso8601String(),
          md5: md5OfText('abc'),
        ),
      });
      // 远端内容改了但大小没变，mtime 也变了。
      service.seed('r1', 'backup', [
        RemoteEntry(
          path: 'backup/a.txt',
          isDirectory: false,
          size: 3,
          modified: DateTime.utc(2026, 11, 21, 8),
        ),
      ]);
      service.files['backup/a.txt'] = 'xyz'.codeUnits;

      final record = await runner.run(
        _task(dir.path, direction: SyncDirection.remoteToLocalSync),
      );

      expect(record.status, RunStatus.success);
      expect(record.plannedFiles, 1);
      // 读本地旧文件冒充源端摘要会把远端更新判成「仅时间戳变化」而丢掉。
      expect(File('${dir.path}/a.txt').readAsStringSync(), 'xyz');
    });
  });

  test('上传失败的文件不进快照：远端旧内容下一轮还会重传', () async {
    await write('ok.txt', 'abc');
    await write('bad.txt', 'xyz');
    // 远端已有同大小的旧内容；快照里没有这个路径（没有内容基准），所以分类
    // 不会先删远端，上传失败后远端仍是旧内容。
    service.seed('r1', 'backup', [
      const RemoteEntry(path: 'backup/bad.txt', isDirectory: false, size: 3),
    ]);
    service.files['backup/bad.txt'] = 'old'.codeUnits;
    seedSnapshot({});
    service.uploadFailures.add('backup/bad.txt');

    final record = await runner.run(_task(dir.path));

    expect(record.status, RunStatus.partial);
    final saved = savedSnapshot()!;
    // 成功项照常记账。
    expect(saved.files.keys, ['ok.txt']);
    expect(saved.files['ok.txt']!.md5, md5OfText('abc'));
    // 失败项绝不能进快照：写进去等于把「本地新内容」记成「远端已有」，下一轮
    // 大小与时间一致就直接跳过，远端旧内容永远修不回来。
    expect(saved.files.containsKey('bad.txt'), isFalse);
  });

  // ---------------------------------------------------------------- 同步垃圾箱

  group('同步不删除文件（.Delete）', () {
    late _MoverService mover;
    late List<({String from, String to})> moves;

    /// 每个用例自己装配 runner：垃圾箱开关和 move 回调都要能单独调。
    DirectRunService buildRunner({bool keepDeleted = true}) => DirectRunService(
      service: mover,
      remotes: remotes,
      tasks: tasks,
      runs: runs,
      delete: (cfg, path) async => deletes.add(path),
      move: (cfg, from, to) => mover.move(cfg, from, to),
      keepDeleted: keepDeleted,
      retryFactory: () => RetryPolicy(sleep: (_) async {}, jitter: () => 1),
      idFactory: () => 'run-trash',
      clock: () => DateTime.utc(2026, 12, 1, 9),
      deviceId: 'test-device',
      transferSettings: const TransferSettings(
        uploadConcurrency: 1,
        downloadConcurrency: 1,
      ),
    );

    setUp(() {
      mover = _MoverService();
      // 用例里的 seedSnapshot / savedSnapshot 都走 `service`，统一换成会搬家的假远端。
      service = mover;
      moves = mover.moves;
    });

    /// 快照替换也走同一个 move 回调（`.qbackup/xxx.tmp` → 正式文件），
    /// 断言垃圾箱动作时得把它滤掉。
    List<({String from, String to})> trashMoves() => [
      for (final move in moves)
        if (!move.from.contains('/.qbackup/')) move,
    ];

    test('远端多余文件挪进 .Delete，保留相对路径', () async {
      await write('a.txt', 'x');
      // 目录 `Txt` 本身在源端还在（只剩 keep.txt），这样被删的才是「文件」
      // 而不是整个目录。
      await write('Txt/keep.txt', 'keep');
      mover.files['backup/Txt/old.txt'] = 'old'.codeUnits;
      seedSnapshot(const {});

      final record = await buildRunner().run(_task(dir.path));

      expect(record.status, RunStatus.success);
      // 计数照旧算「删了 1 个」：目标端确实不再有这个文件。
      expect(record.deletedFiles, 1);
      expect(deletes, isEmpty, reason: '开关开着就不该发 DELETE');
      expect(trashMoves(), [
        (from: 'backup/Txt/old.txt', to: 'backup/.Delete/Txt/old.txt'),
      ]);
      expect(mover.files.containsKey('backup/Txt/old.txt'), isFalse);
      expect(mover.files['backup/.Delete/Txt/old.txt'], 'old'.codeUnits);
    });

    test('整目录被删：整个文件夹挪进 .Delete，而不是逐个文件', () async {
      await write('a.txt', 'x');
      mover.files['backup/Txt/sub/a.txt'] = 'aa'.codeUnits;
      mover.files['backup/Txt/b.txt'] = 'bb'.codeUnits;
      seedSnapshot({
        'Txt/sub/a.txt': SyncEntry(size: 2, mtime: staleMtime, md5: 'ff'),
        'Txt/b.txt': SyncEntry(size: 2, mtime: staleMtime, md5: 'ff'),
      });

      final record = await buildRunner().run(_task(dir.path));

      expect(record.status, RunStatus.success);
      // 一条目录 MOVE 带走整棵子树：逐文件 MOVE 只会多打几次网络。
      expect(trashMoves(), [(from: 'backup/Txt', to: 'backup/.Delete/Txt')]);
      expect(mover.files.containsKey('backup/Txt/sub/a.txt'), isFalse);
      expect(mover.files['backup/.Delete/Txt/sub/a.txt'], 'aa'.codeUnits);
    });

    test('关掉开关后恢复真删，不进垃圾箱', () async {
      await write('a.txt', 'x');
      mover.seed('r1', 'backup', [
        const RemoteEntry(path: 'backup/old.txt', isDirectory: false, size: 9),
      ]);
      seedSnapshot(const {});

      final record = await buildRunner(keepDeleted: false).run(_task(dir.path));

      expect(record.status, RunStatus.success);
      expect(record.deletedFiles, 1);
      expect(deletes, ['backup/old.txt']);
      expect(trashMoves(), isEmpty);
    });

    test('.Delete 目录不参与同步：既不传上去也不当成多余删掉', () async {
      await write('a.txt', 'x');
      mover.seed('r1', 'backup', [
        const RemoteEntry(
          path: 'backup/.Delete/trash.txt',
          isDirectory: false,
          size: 5,
        ),
      ]);
      mover.files['backup/.Delete/trash.txt'] = 'trash'.codeUnits;
      seedSnapshot(const {});

      final record = await buildRunner().run(_task(dir.path));

      expect(record.status, RunStatus.success);
      expect(record.deletedFiles, 0);
      expect(deletes, isEmpty);
      expect(trashMoves(), isEmpty);
      // 垃圾箱里的东西原封不动，别被自己的同步逻辑吃掉。
      expect(mover.files['backup/.Delete/trash.txt'], 'trash'.codeUnits);
    });

    test('反向同步：本地多余文件挪进本地 .Delete', () async {
      await write('old.txt', 'gone');
      mover.seed('r1', 'backup', [
        const RemoteEntry(path: 'backup/keep.txt', isDirectory: false, size: 4),
      ]);
      mover.files['backup/keep.txt'] = 'keep'.codeUnits;
      seedSnapshot({
        'keep.txt': SyncEntry(size: 4, mtime: staleMtime, md5: 'ff'),
        'old.txt': SyncEntry(size: 4, mtime: staleMtime, md5: 'ff'),
      });

      final record = await buildRunner().run(
        _task(dir.path, direction: SyncDirection.remoteToLocalSync),
      );

      expect(record.status, RunStatus.success);
      expect(deletes, isEmpty);
      final trashed = File('${dir.path}/.Delete/old.txt');
      expect(trashed.existsSync(), isTrue);
      expect(trashed.readAsStringSync(), 'gone');
      expect(File('${dir.path}/old.txt').existsSync(), isFalse);
      // 反向同步正常文件照旧下载。
      expect(File('${dir.path}/keep.txt').readAsStringSync(), 'keep');
    });

    test('反向同步：本地整目录挪进本地 .Delete', () async {
      await write('Txt/a.txt', 'aa');
      seedSnapshot(const {});

      final record = await buildRunner().run(
        _task(dir.path, direction: SyncDirection.remoteToLocalSync),
      );

      expect(record.status, RunStatus.success);
      expect(Directory('${dir.path}/Txt').existsSync(), isFalse);
      expect(File('${dir.path}/.Delete/Txt/a.txt').readAsStringSync(), 'aa');
    });

    test('局域网目标不受「同步不删除文件」影响：始终直接删远端文件', () async {
      final lanRemote = RemoteConfig(
        id: 'lan1',
        name: '客厅电脑',
        kind: RemoteKind.lan,
        lan: LanRemoteConfig(
          fingerprint: 'fp-lan-1',
          alias: '客厅电脑',
          pairingCodeSealed: sealField('123456'),
        ),
      );
      await remotes.save(lanRemote);
      await write('a.txt', 'x');
      mover.seed('lan1', 'backup', [
        const RemoteEntry(path: 'backup/old.txt', isDirectory: false, size: 9),
      ]);
      // 局域网快照按设备指纹区分账本，预置一份空基准。
      const lanTarget = SyncSnapshotTarget(
        kind: 'lan',
        name: '客厅电脑',
        path: 'backup',
        id: 'fp-lan-1',
      );
      final snapFile = SyncSnapshotLocator(syncDir).fileFor(lanTarget);
      snapFile.parent.createSync(recursive: true);
      snapFile.writeAsStringSync(
        SyncSnapshot(
          generatedAt: DateTime.utc(2026, 11, 1),
          files: const {},
          target: lanTarget,
        ).encodeJson(),
      );

      final record = await buildRunner(keepDeleted: true).run(
        _task(dir.path).copyWith(
          remote: const LanTarget(deviceId: 'lan1', path: 'backup'),
        ),
      );

      expect(record.status, RunStatus.success);
      expect(record.deletedFiles, 1);
      // 开关开着也直接 DELETE，不产生 .Delete 的 MOVE。
      expect(deletes, ['backup/old.txt']);
      expect(trashMoves(), isEmpty);
    });

    test('局域网目标反向同步：本地多余文件也直接删除', () async {
      final lanRemote = RemoteConfig(
        id: 'lan1',
        name: '客厅电脑',
        kind: RemoteKind.lan,
        lan: LanRemoteConfig(
          fingerprint: 'fp-lan-1',
          alias: '客厅电脑',
          pairingCodeSealed: sealField('123456'),
        ),
      );
      await remotes.save(lanRemote);
      await write('old.txt', 'gone');
      mover.files['backup/keep.txt'] = 'keep'.codeUnits;
      const lanTarget = SyncSnapshotTarget(
        kind: 'lan',
        name: '客厅电脑',
        path: 'backup',
        id: 'fp-lan-1',
      );
      final snapFile = SyncSnapshotLocator(syncDir).fileFor(lanTarget);
      snapFile.parent.createSync(recursive: true);
      snapFile.writeAsStringSync(
        SyncSnapshot(
          generatedAt: DateTime.utc(2026, 11, 1),
          files: {
            'keep.txt': SyncEntry(
              size: 4,
              mtime: staleMtime,
              md5: md5OfText('keep'),
            ),
            'old.txt': SyncEntry(
              size: 4,
              mtime: staleMtime,
              md5: md5OfText('gone'),
            ),
          },
          target: lanTarget,
        ).encodeJson(),
      );

      final record = await buildRunner(keepDeleted: true).run(
        _task(dir.path, direction: SyncDirection.remoteToLocalSync).copyWith(
          remote: const LanTarget(deviceId: 'lan1', path: 'backup'),
        ),
      );

      expect(record.status, RunStatus.success);
      expect(record.deletedFiles, 1);
      expect(deletes, isEmpty, reason: '本地删除不走远端 delete 回调');
      expect(File('${dir.path}/old.txt').existsSync(), isFalse);
      expect(Directory('${dir.path}/.Delete').existsSync(), isFalse);
      expect(File('${dir.path}/keep.txt').readAsStringSync(), 'keep');
    });
  });
}
