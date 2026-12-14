import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/archive/archive_engine.dart';
import 'package:qbackup/data/local/compress_task_snapshot_store.dart';
import 'package:qbackup/data/services/local_compress_run_service.dart';
import 'package:qbackup/data/verify/hash.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/compress_task_snapshot.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/run_item.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/planning/compress_task_planner.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';
import 'package:qbackup/domain/run/run_store.dart';
import 'package:qbackup/domain/scanning/local_scanner.dart';
import 'package:qbackup/features/compress_tasks/application/compress_task_detail_controller.dart';

/// 内存版运行历史：记录 + 明细，验证「执行写进进度页历史」而不碰数据库。
class _MemoryHistory implements RunHistoryWriter {
  final Map<String, RunRecord> records = {};
  final Map<String, List<RunItem>> items = {};

  @override
  Future<void> save(RunRecord record) async => records[record.id] = record;

  @override
  Future<void> update(RunRecord record) async => records[record.id] = record;

  @override
  Future<void> recordItem(String runId, RunItem item) async {
    final list = items.putIfAbsent(runId, () => <RunItem>[]);
    list.removeWhere(
      (old) => old.relPath == item.relPath && old.action == item.action,
    );
    list.add(item);
  }
}

void main() {
  late Directory root;
  late CompressTaskSnapshotStore store;
  late Task task;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('qbackup-detail');
    for (final name in ['Docs', 'Pics', 'New']) {
      await Directory('${root.path}/src/$name').create(recursive: true);
    }
    await Directory('${root.path}/out').create(recursive: true);
    await File('${root.path}/src/Docs/a.txt').writeAsString('doc-a');
    await File('${root.path}/src/Pics/p.txt').writeAsString('pic');
    await File('${root.path}/src/New/n.txt').writeAsString('new');
    // Docs 的包还在但大小对不上快照；Pics 的包被删；Gone 的目录没了。
    await File('${root.path}/out/Docs.zip').writeAsString('x');
    await File('${root.path}/out/Gone.zip').writeAsString('x');

    store = await CompressTaskSnapshotStore.open(
      '${root.path}/state/compress.sqlite',
    );
    await store.save(
      't1',
      const CompressTaskSnapshot(
        files: {
          'Docs/a.txt': SnapshotFile(size: 0, checksum: 'old'),
          'Pics/p.txt': SnapshotFile(size: 3, checksum: 'old'),
          'Gone/g.txt': SnapshotFile(size: 3, checksum: 'old'),
        },
        archives: {
          'Docs.zip': SnapshotArchive(
            name: 'Docs.zip',
            rootRelPath: 'Docs',
            size: 1,
            checksum: 'old',
          ),
          'Pics.zip': SnapshotArchive(
            name: 'Pics.zip',
            rootRelPath: 'Pics',
            size: 3,
            checksum: 'old',
          ),
          'Gone.zip': SnapshotArchive(
            name: 'Gone.zip',
            rootRelPath: 'Gone',
            size: 1,
            checksum: 'old',
          ),
        },
      ),
    );

    task = Task(
      id: 't1',
      name: '压缩任务',
      direction: SyncDirection.localToRemoteCopy,
      mode: TransferMode.compress,
      checksum: ChecksumPolicy.size,
      local: LocalRoot.path('${root.path}/src'),
      compress: CompressConfig(
        outputPath: '${root.path}/out',
        roots: const [
          RootSelection(relPath: 'Docs'),
          RootSelection(relPath: 'Pics'),
        ],
      ),
      remote: LocalTarget(path: '${root.path}/out'),
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 1),
    );
  });

  tearDown(() async {
    try {
      if (await root.exists()) await root.delete(recursive: true);
    } on FileSystemException {
      // Windows 上偶尔还有句柄没释放，留着临时目录不影响结论。
    }
  });

  CompressTaskDetailController controller({RunHistoryWriter? history}) =>
      CompressTaskDetailController(
        task: task,
        snapshotStore: store,
        runService: LocalCompressRunService(
          engine: DartArchiveEngine(useIsolate: false),
          store: store,
        ),
        globalExcludes: const ExcludeRuleSet(),
        history: history,
        scan: (path) async => (await const LocalScanner().scan(path)).entries,
        hasher: hashFile,
      );

  test('打开页面即比对：四种状态与对应动作', () async {
    final detail = controller();
    await detail.load();

    expect(detail.plan, isNotNull);
    expect(detail.loading, isFalse);
    final rows = {for (final row in detail.plan!.rows) row.rootRelPath: row};
    expect(rows['Docs']!.status, CompressRowStatus.modified);
    expect(rows['Docs']!.action, CompressRowAction.compress);
    expect(rows['Pics']!.status, CompressRowStatus.archiveMissing);
    expect(rows['Pics']!.action, CompressRowAction.recompress);
    expect(rows['New']!.status, CompressRowStatus.added);
    expect(rows['Gone']!.status, CompressRowStatus.folderDeleted);
    expect(rows['Gone']!.action, CompressRowAction.deleteArchive);
    expect(detail.plan!.compressCount, 3);
    expect(detail.plan!.deleteCount, 1);
    // 逐根比对：每一行都算过一遍，进度要正好收尾。
    expect(detail.loadingTotal, detail.plan!.rows.length);
    expect(detail.loadingDone, detail.loadingTotal);
    detail.dispose();
  });

  test('进页面先摆出占位行：一级子项先成形，扫完再逐根填状态', () async {
    final scanGate = Completer<void>();
    final detail = CompressTaskDetailController(
      task: task,
      snapshotStore: store,
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: store,
      ),
      globalExcludes: const ExcludeRuleSet(),
      // 列目录是毫秒级的：不等整棵树扫完，先把行序立起来。
      topLevels: (_) async => const [
        FsEntry(path: 'Docs', isDirectory: true),
        FsEntry(path: 'Pics', isDirectory: true),
        FsEntry(path: 'New', isDirectory: true),
      ],
      scan: (path) async {
        await scanGate.future;
        return (await const LocalScanner().scan(path)).entries;
      },
      hasher: hashFile,
    );

    final loading = detail.load();
    // 行序先成形；「正在扫哪一根」要等归档状态读完、真正进循环才置位，
    // 所以两个条件都要等到，否则会抢在 scanningRoot 赋值前断言。
    for (
      var i = 0;
      i < 200 && (detail.order.isEmpty || detail.scanningRoot == null);
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    // 磁盘上的三个根 + 快照里还有包的 Gone，一起先占位。
    expect(detail.order, ['Docs', 'Gone', 'New', 'Pics']);
    expect(detail.loading, isTrue);
    for (final root in detail.order) {
      expect(detail.rowOf(root), isNull, reason: root);
    }
    // 占位行不算工作：这时还没有计划（页面上不会先闪「待压缩 0」），
    // 执行按钮也不会亮。
    expect(detail.plan, isNull);
    // 扫描器卡在第一根上：只有它在「扫描中」，其余排队。
    expect(detail.scanningRoot, 'Docs');

    scanGate.complete();
    await loading;

    for (final root in detail.order) {
      expect(detail.rowOf(root), isNotNull, reason: root);
    }
    expect(detail.plan!.rows.length, detail.order.length);
    detail.dispose();
  });

  test('行序：文件夹在前、散文件在后，两组各自按名称排序', () async {
    final detail = CompressTaskDetailController(
      task: task,
      snapshotStore: store,
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: store,
      ),
      globalExcludes: const ExcludeRuleSet(),
      // 名字故意交叉：纯按名称混排会把 a-note.txt 排到 Alpha 前面。
      topLevels: (_) async => const [
        FsEntry(path: 'a-note.txt', isDirectory: false, size: 1),
        FsEntry(path: 'Zeta', isDirectory: true),
        FsEntry(path: 'z-pack.zip', isDirectory: false, size: 1),
        FsEntry(path: 'Alpha', isDirectory: true),
      ],
      scan: (_) async => const {},
      archiveStats: (_, _) async => const {},
      hasher: (_, _) async => 'h',
    );
    await detail.load();

    // 文件夹 a-z（Docs / Pics / Gone 是任务配置与快照里的根），之后才是散文件 a-z。
    expect(detail.order, [
      'Alpha',
      'Docs',
      'Gone',
      'Pics',
      'Zeta',
      'a-note.txt',
      'z-pack.zip',
    ]);
    detail.dispose();
  });

  test('执行后压缩包按状态生成/删除，快照与表格同步归零', () async {
    final detail = controller();
    await detail.load();

    final outcome = await detail.run();

    expect(outcome, isNotNull);
    expect(outcome!.ok, isTrue);
    expect(outcome.writtenCount, 3);
    expect(outcome.deletedCount, 1);
    expect(File('${root.path}/out/Docs.zip').existsSync(), isTrue);
    expect(File('${root.path}/out/Pics.zip').existsSync(), isTrue);
    expect(File('${root.path}/out/New.zip').existsSync(), isTrue);
    expect(File('${root.path}/out/Gone.zip').existsSync(), isFalse);

    final snapshot = await store.load('t1');
    expect(
      snapshot!.archives.keys,
      containsAll(['Docs.zip', 'Pics.zip', 'New.zip']),
    );
    expect(snapshot.archives.containsKey('Gone.zip'), isFalse);
    expect(snapshot.files.keys, isNot(contains('Gone/g.txt')));

    // 表里的状态由执行结果逐行写回，不应再有待处理项。
    expect(detail.plan!.hasWork, isFalse);
    expect(detail.completed, 4);
    detail.dispose();
  });

  test('某个根执行失败：错误记在该行上，其余行照常完成并落盘', () async {
    final detail = controller();
    await detail.load();
    // 扫描之后把 Docs 的源文件删掉：压这一个根必然失败（等价于被别的程序独占）。
    File('${root.path}/src/Docs/a.txt').deleteSync();

    final outcome = await detail.run();

    expect(outcome, isNotNull);
    expect(outcome!.ok, isFalse);
    final failed = outcome.failed.single;
    expect(failed.rootRelPath, 'Docs');
    expect(failed.errorCode, 'archive.io');
    expect(failed.errorPath, endsWith('a.txt'));
    expect(failed.errorMessage, isNotEmpty);

    // 失败的行原样留着（仍旧待压缩），其余行已经完成。
    expect(detail.rowOf('Docs')!.action, CompressRowAction.compress);
    expect(detail.rowOf('Pics')!.action, CompressRowAction.none);
    expect(detail.rowOf('New')!.action, CompressRowAction.none);
    expect(detail.plan!.compressCount, 1);
    expect(detail.completed, 4);

    // 成功的两行已经写进快照；失败的行没有改写自己的记录。
    final saved = (await store.load('t1'))!;
    expect(saved.archives['Pics.zip']!.size, greaterThan(3));
    expect(saved.archives['New.zip']!.size, greaterThan(3));
    expect(saved.archives['Docs.zip']!.size, 1);
    detail.dispose();
  });

  test('只有高频文件变动：只重打 _hot 包，普通包和快照都不动', () async {
    final dir = await Directory.systemTemp.createTemp('qbackup-hot-split');
    addTearDown(() async {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
      } on FileSystemException {
        // Windows 上句柄偶尔没释放，留着临时目录不影响结论。
      }
    });
    await Directory('${dir.path}/src/Docs/Hot').create(recursive: true);
    await Directory('${dir.path}/out').create(recursive: true);
    await File('${dir.path}/src/Docs/cold.txt').writeAsString('cold');
    // 快照里高频文件记 1 字节，磁盘上是 8 字节 → 只有高频部分变了。
    await File('${dir.path}/src/Docs/Hot/a.txt').writeAsString('new-hot');

    const normalZipBytes = 'NORMAL-ZIP-UNCHANGED';
    final normalZip = File('${dir.path}/out/Docs.zip');
    final hotZip = File('${dir.path}/out/Docs_hot.zip');
    await normalZip.writeAsString(normalZipBytes);
    await hotZip.writeAsString('x');

    final hotStore = await CompressTaskSnapshotStore.open(
      '${dir.path}/state/compress.sqlite',
    );
    await hotStore.save(
      't1',
      CompressTaskSnapshot(
        checksumPolicy: ChecksumPolicy.size.name,
        files: {
          'Docs/cold.txt': SnapshotFile(
            size: 4,
            modified: File('${dir.path}/src/Docs/cold.txt').lastModifiedSync(),
          ),
          'Docs/Hot/a.txt': const SnapshotFile(size: 1),
        },
        archives: {
          'Docs.zip': SnapshotArchive(
            name: 'Docs.zip',
            rootRelPath: 'Docs',
            size: normalZipBytes.length,
            checksum: '',
            modified: normalZip.lastModifiedSync(),
          ),
          'Docs_hot.zip': SnapshotArchive(
            name: 'Docs_hot.zip',
            rootRelPath: 'Docs',
            size: 1,
            checksum: '',
            modified: hotZip.lastModifiedSync(),
          ),
        },
      ),
    );
    final hotTask = Task(
      id: 't1',
      name: '压缩任务',
      direction: SyncDirection.localToRemoteCopy,
      mode: TransferMode.compress,
      checksum: ChecksumPolicy.size,
      local: LocalRoot.path('${dir.path}/src'),
      compress: CompressConfig(
        outputPath: '${dir.path}/out',
        roots: const [RootSelection(relPath: 'Docs')],
        highFreq: const HighFreqSpec(paths: ['Docs/Hot']),
      ),
      remote: LocalTarget(path: '${dir.path}/out'),
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 1),
    );

    final history = _MemoryHistory();
    final detail = CompressTaskDetailController(
      task: hotTask,
      snapshotStore: hotStore,
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: hotStore,
      ),
      globalExcludes: const ExcludeRuleSet(),
      history: history,
      topLevels: (_) async => const [FsEntry(path: 'Docs', isDirectory: true)],
      scan: (path) async => (await const LocalScanner().scan(path)).entries,
      hasher: hashFile,
    );

    await detail.load();
    final row = detail.plan!.rows.single;
    expect(row.status, CompressRowStatus.modified);
    expect(row.rebuildArtifacts.map((artifact) => artifact.name), [
      'Docs_hot.zip',
    ]);

    final outcome = await detail.run();

    expect(outcome, isNotNull);
    expect(outcome!.ok, isTrue);
    // 普通包一个字节都没动，高频包被重新打过。
    expect(normalZip.readAsStringSync(), normalZipBytes);
    expect(hotZip.lengthSync(), greaterThan(1));
    // 快照里两个包都还在，普通包沿用旧的大小。
    final saved = await hotStore.load('t1');
    expect(saved!.archives.keys, containsAll(['Docs.zip', 'Docs_hot.zip']));
    expect(saved.archives['Docs.zip']!.size, normalZipBytes.length);
    // 表格里两个包都还在，且没有待处理项。
    expect(
      detail.rowOf('Docs')!.archives.map((archive) => archive.name).toSet(),
      {'Docs.zip', 'Docs_hot.zip'},
    );
    expect(detail.plan!.hasWork, isFalse);
    // 历史明细只记真正动过的高频包。
    final record = history.records.values.single;
    expect(history.items[record.id]!.map((item) => item.relPath).toList(), [
      'Docs_hot.zip',
    ]);
    detail.dispose();
  });

  test('执行写进进度页历史：一个压缩包一条增删改明细', () async {
    final history = _MemoryHistory();
    final detail = controller(history: history);
    await detail.load();

    await detail.run();

    final record = history.records.values.single;
    expect(record.taskId, 't1');
    expect(record.status, RunStatus.success);
    expect(record.finishedAt, isNotNull);
    expect(record.plannedFiles, 4);
    expect(record.doneFiles, 4);
    expect(record.deletedFiles, 1);

    final items = {
      for (final item in history.items[record.id]!) item.relPath: item,
    };
    // 原有的包被重压 = 修改；包被删后重新产出 = 新增；目录没了清包 = 删除。
    expect(items['Docs.zip']!.action, RunItemAction.modify);
    expect(items['Pics.zip']!.action, RunItemAction.add);
    expect(items['New.zip']!.action, RunItemAction.add);
    expect(items['Gone.zip']!.action, RunItemAction.delete);
    for (final item in items.values) {
      expect(item.status, RunItemStatus.ok, reason: item.relPath);
    }
    detail.dispose();
  });

  test('单行执行不进历史：只有整条任务执行才算一次运行', () async {
    final history = _MemoryHistory();
    final detail = controller(history: history);
    await detail.load();
    final docs = detail.plan!.rows.firstWhere(
      (row) => row.rootRelPath == 'Docs',
    );

    final outcome = await detail.run(only: docs);

    expect(outcome, isNotNull);
    expect(history.records, isEmpty);
    expect(history.items, isEmpty);
    detail.dispose();
  });

  test('单行压缩后不重扫整棵树，只把新包与快照更新掉', () async {
    var scans = 0;
    final detail = CompressTaskDetailController(
      task: task,
      snapshotStore: store,
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: store,
      ),
      globalExcludes: const ExcludeRuleSet(),
      scan: (path) async {
        scans++;
        return (await const LocalScanner().scan(path)).entries;
      },
      hasher: hashFile,
    );
    await detail.load();
    // 逐根扫描：每个一级子文件夹一次，扫完各自的行就出来了。
    final scansAfterLoad = scans;
    expect(scansAfterLoad, greaterThanOrEqualTo(1));

    var relabeledLoading = false;
    detail.addListener(() {
      if (detail.loading) relabeledLoading = true;
    });

    final docs = detail.plan!.rows.firstWhere(
      (row) => row.rootRelPath == 'Docs',
    );
    final outcome = await detail.run(only: docs);

    expect(outcome, isNotNull);
    expect(outcome!.ok, isTrue);
    // 关键：点这一行的「压缩」不会再把源目录重扫一遍。
    expect(scans, scansAfterLoad);
    expect(relabeledLoading, isFalse);

    final row = detail.rowOf('Docs')!;
    expect(row.status, CompressRowStatus.unchanged);
    expect(row.action, CompressRowAction.none);
    expect(row.archives.single.name, 'Docs.zip');
    expect(
      row.archives.single.size,
      File('${root.path}/out/Docs.zip').lengthSync(),
    );
    // 其它行原样保留，仍旧待压缩。
    expect(detail.plan!.compressCount, 2);

    // 快照已跟上：下次打开详情页不会把刚压好的 Docs 判成「要重压」。
    final again = controller();
    await again.load();
    expect(again.rowOf('Docs')!.status, CompressRowStatus.unchanged);
    again.dispose();
    detail.dispose();
  });

  test('压完一行立刻把新包与真实大小写进输出列，不等收尾重检', () async {
    final detail = controller();
    await detail.load();

    // 只在「执行中」采样：压缩完成的那一刻输出列就该是真实包了，
    // 不该等任何收尾动作。
    final seen = <String, int>{};
    detail.addListener(() {
      if (!detail.running) return;
      for (final row in detail.plan?.rows ?? const <CompressRow>[]) {
        // 本轮将被删掉的旧包也在「执行中」存在过，但它跑完就没了；采进来
        // 会让下面的 lengthSync 撞上「文件已删除」。
        if (row.action == CompressRowAction.deleteArchive) continue;
        for (final archive in row.archives) {
          if (archive.exists) seen[archive.name] = archive.size;
        }
      }
    });

    await detail.run();

    expect(seen.keys, containsAll(['Docs.zip', 'Pics.zip', 'New.zip']));
    for (final entry in seen.entries) {
      expect(
        entry.value,
        File('${root.path}/out/${entry.key}').lengthSync(),
        reason: entry.key,
      );
      expect(entry.value, greaterThan(0), reason: entry.key);
    }
    detail.dispose();
  });

  test('只执行单行时其它行保持原状', () async {
    final detail = controller();
    await detail.load();
    final pics = detail.plan!.rows.firstWhere(
      (row) => row.rootRelPath == 'Pics',
    );

    await detail.run(only: pics);

    expect(File('${root.path}/out/Pics.zip').existsSync(), isTrue);
    expect(File('${root.path}/out/New.zip').existsSync(), isFalse);
    expect(File('${root.path}/out/Gone.zip').existsSync(), isTrue);
    expect(
      detail.plan!.rows.firstWhere((row) => row.rootRelPath == 'New').status,
      CompressRowStatus.added,
    );
    detail.dispose();
  });

  test('加密任务执行时必须带口令', () async {
    final config = task.compress!;
    task = task.copyWith(
      compress: CompressConfig(
        outputPath: config.outputPath,
        roots: const [
          RootSelection(relPath: 'Docs', encrypt: ZipEncryptScope.all),
        ],
        password: const PasswordSpec(hash: 'x'),
      ),
    );
    final detail = CompressTaskDetailController(
      task: task,
      snapshotStore: store,
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: store,
      ),
      scan: (path) async => (await const LocalScanner().scan(path)).entries,
      hasher: hashFile,
    );
    await detail.load();

    final without = await detail.run();
    expect(without, isNull);
    expect(detail.errorCode, 'compress.password.required');

    final withPassword = await detail.run(password: 'secret');
    expect(withPassword, isNotNull);
    expect(withPassword!.ok, isTrue);
    expect(File('${root.path}/out/Docs_enc.zip').existsSync(), isTrue);
    detail.dispose();
  });

  group('根目录散文件：不压缩，直接复制到保存文件夹', () {
    late Directory dir;
    late CompressTaskSnapshotStore looseStore;
    late Task looseTask;
    late LocalCompressRunService runService;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('qbackup-loose');
      await Directory('${dir.path}/src/Docs').create(recursive: true);
      await Directory('${dir.path}/out').create(recursive: true);
      await File('${dir.path}/src/Docs/a.txt').writeAsString('doc');
      await File('${dir.path}/src/note.txt').writeAsString('note');
      await File('${dir.path}/src/pack.zip').writeAsString('zip-bytes');

      looseStore = await CompressTaskSnapshotStore.open(
        '${dir.path}/state/compress.sqlite',
      );
      runService = LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: looseStore,
      );
      looseTask = Task(
        id: 'loose',
        name: '压缩任务',
        direction: SyncDirection.localToRemoteCopy,
        mode: TransferMode.compress,
        checksum: ChecksumPolicy.size,
        local: LocalRoot.path('${dir.path}/src'),
        compress: CompressConfig(
          outputPath: '${dir.path}/out',
          roots: const [RootSelection(relPath: 'Docs')],
        ),
        remote: LocalTarget(path: '${dir.path}/out'),
        createdAt: DateTime.utc(2026, 1, 1),
        updatedAt: DateTime.utc(2026, 1, 1),
      );
    });

    tearDown(() async {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
      } on FileSystemException {
        // Windows 上偶尔还有句柄没释放，留着临时目录不影响结论。
      }
    });

    CompressTaskDetailController looseController() =>
        CompressTaskDetailController(
          task: looseTask,
          snapshotStore: looseStore,
          runService: runService,
          globalExcludes: const ExcludeRuleSet(),
          scan: (path) async => (await const LocalScanner().scan(path)).entries,
          hasher: hashFile,
        );

    test('散文件单独成行，执行时复制而不是压成 zip', () async {
      final detail = looseController();
      await detail.load();

      final rows = {for (final row in detail.plan!.rows) row.rootRelPath: row};
      expect(rows.keys, containsAll(['Docs', 'note.txt', 'pack.zip']));
      expect(rows['note.txt']!.kind, CompressRowKind.file);
      expect(rows['note.txt']!.action, CompressRowAction.copyFile);
      expect(rows['note.txt']!.artifacts, isEmpty);
      expect(detail.plan!.copyCount, 2);
      expect(detail.plan!.compressCount, 1);

      final outcome = await detail.run();

      expect(outcome, isNotNull);
      expect(outcome!.ok, isTrue);
      expect(File('${dir.path}/out/Docs.zip').existsSync(), isTrue);
      // 原样复制过去（同名覆盖），不产生 note.txt.zip。
      expect(File('${dir.path}/out/note.txt').readAsStringSync(), 'note');
      expect(File('${dir.path}/out/pack.zip').readAsStringSync(), 'zip-bytes');
      expect(File('${dir.path}/out/note.txt.zip').existsSync(), isFalse);
      expect(detail.plan!.hasWork, isFalse);

      // 快照记下副本基准，再打开一次页面不会又判成待复制。
      final saved = await looseStore.load('loose');
      expect(saved!.copies.keys, containsAll(['note.txt', 'pack.zip']));

      final again = looseController();
      await again.load();
      expect(again.rowOf('note.txt')!.status, CompressRowStatus.unchanged);
      expect(again.plan!.hasWork, isFalse);
      again.dispose();
      detail.dispose();
    });

    test('源文件变了覆盖副本，源文件删了删掉副本', () async {
      final detail = looseController();
      await detail.load();
      await detail.run();
      expect(File('${dir.path}/out/note.txt').readAsStringSync(), 'note');

      // 改内容 → 已变更 → 执行后副本被覆盖。
      await File('${dir.path}/src/note.txt').writeAsString('note-v2');
      await detail.load();
      expect(detail.rowOf('note.txt')!.status, CompressRowStatus.modified);
      expect(detail.rowOf('note.txt')!.action, CompressRowAction.copyFile);

      await detail.run();
      expect(File('${dir.path}/out/note.txt').readAsStringSync(), 'note-v2');

      // 删源文件 → 文件删除 → 执行后保存文件夹里的副本一起删掉。
      await File('${dir.path}/src/pack.zip').delete();
      await detail.load();
      final row = detail.rowOf('pack.zip')!;
      expect(row.status, CompressRowStatus.folderDeleted);
      expect(row.action, CompressRowAction.deleteArchive);

      final outcome = await detail.run();
      expect(outcome!.ok, isTrue);
      expect(File('${dir.path}/out/pack.zip').existsSync(), isFalse);
      expect(detail.rowOf('pack.zip'), isNull);
      final saved = await looseStore.load('loose');
      expect(saved!.copies.containsKey('pack.zip'), isFalse);
      expect(saved.files.containsKey('pack.zip'), isFalse);
      detail.dispose();
    });
  });

  test('空文件夹也能压缩：显示「新增」，包里带一个目录条目；目录没了能删包', () async {
    final dir = await Directory.systemTemp.createTemp('qbackup-empty-folder');
    addTearDown(() async {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
      } on FileSystemException {
        // Windows 上句柄偶尔没释放，留着临时目录不影响结论。
      }
    });
    await Directory('${dir.path}/src/Empty').create(recursive: true);
    await Directory('${dir.path}/out').create(recursive: true);
    final emptyStore = await CompressTaskSnapshotStore.open(
      '${dir.path}/state/compress.sqlite',
    );
    final engine = DartArchiveEngine(useIsolate: false);
    final emptyTask = Task(
      id: 'empty',
      name: '压缩任务',
      direction: SyncDirection.localToRemoteCopy,
      mode: TransferMode.compress,
      checksum: ChecksumPolicy.size,
      local: LocalRoot.path('${dir.path}/src'),
      compress: CompressConfig(
        outputPath: '${dir.path}/out',
        roots: const [RootSelection(relPath: 'Empty')],
      ),
      remote: LocalTarget(path: '${dir.path}/out'),
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 1),
    );
    final detail = CompressTaskDetailController(
      task: emptyTask,
      snapshotStore: emptyStore,
      runService: LocalCompressRunService(engine: engine, store: emptyStore),
      globalExcludes: const ExcludeRuleSet(),
      scan: (path) async => (await const LocalScanner().scan(path)).entries,
      hasher: hashFile,
    );

    await detail.load();
    // 空文件夹不再被当成「文件夹已删除」：首次压缩就是一行「新增 / 压缩」。
    final row = detail.plan!.rows.single;
    expect(row.status, CompressRowStatus.added);
    expect(row.action, CompressRowAction.compress);
    expect(row.artifacts.single.name, 'Empty.zip');
    expect(
      row.artifacts.single.entries('${dir.path}/src').single.isDirectory,
      isTrue,
    );

    final outcome = await detail.run();
    expect(outcome!.ok, isTrue);
    final zip = File('${dir.path}/out/Empty.zip');
    expect(zip.existsSync(), isTrue);
    // 包里只有一个目录条目：解压后能还原这个空文件夹。
    final entries = await engine.list(zip.path);
    expect(entries.single.isDirectory, isTrue);
    expect(entries.single.name, 'Empty/');
    expect(detail.plan!.hasWork, isFalse);
    final saved = await emptyStore.load('empty');
    expect(saved!.archives.keys, contains('Empty.zip'));

    // 空文件夹被删掉：这一行变成「文件夹删除」，执行后把包清掉。
    await Directory('${dir.path}/src/Empty').delete();
    await detail.load();
    final gone = detail.rowOf('Empty')!;
    expect(gone.status, CompressRowStatus.folderDeleted);
    expect(gone.action, CompressRowAction.deleteArchive);

    await detail.run();
    expect(zip.existsSync(), isFalse);
    detail.dispose();
  });

  test('仅压缩选中的文件夹：勾中的出包，未勾的旧包列为待删除', () async {
    await File('${root.path}/src/note.txt').writeAsString('n');
    final picked = Task(
      id: 't1',
      name: '压缩任务',
      direction: SyncDirection.localToRemoteCopy,
      mode: TransferMode.compress,
      checksum: ChecksumPolicy.size,
      local: LocalRoot.path('${root.path}/src'),
      compress: CompressConfig(
        outputPath: '${root.path}/out',
        roots: const [RootSelection(relPath: 'Docs')],
        onlySelected: true,
        selectedItems: const {'Docs', 'note.txt'},
      ),
      remote: LocalTarget(path: '${root.path}/out'),
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 1),
    );
    final detail = CompressTaskDetailController(
      task: picked,
      snapshotStore: store,
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: store,
      ),
      globalExcludes: const ExcludeRuleSet(),
      scan: (path) async => (await const LocalScanner().scan(path)).entries,
      hasher: hashFile,
    );

    await detail.load();

    // Pics / Gone 有历史包但没勾：按「用户主动移出 = 文件夹被删了」列出待删除；
    // New 只在磁盘上、没勾也没有历史包，所以不进表。
    expect(detail.order, ['Docs', 'Gone', 'Pics', 'note.txt']);
    expect(detail.plan!.rows.map((row) => row.rootRelPath), [
      'Docs',
      'Gone',
      'Pics',
      'note.txt',
    ]);
    expect(detail.rowOf('Docs')!.action, CompressRowAction.compress);
    expect(detail.rowOf('note.txt')!.action, CompressRowAction.copyFile);
    expect(detail.rowOf('Pics')!.action, CompressRowAction.deleteArchive);
    expect(detail.rowOf('Gone')!.action, CompressRowAction.deleteArchive);
    detail.dispose();
  });

  test('扫描报权限错误时这一行不出结果：不能引导用户去删远端的包', () async {
    final detail = CompressTaskDetailController(
      task: task,
      snapshotStore: store,
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: store,
      ),
      globalExcludes: const ExcludeRuleSet(),
      // 只有 Docs 读不动（权限/被占用），其余照常。
      scan: (path) async {
        if (path.endsWith('Docs')) {
          throw const AppError(
            AppErrorCategory.permission,
            code: 'local.denied',
          );
        }
        return (await const LocalScanner().scan(path)).entries;
      },
      hasher: hashFile,
    );

    await detail.load();

    // 既不是「空文件夹」（会拿空包顶掉正常产物），也不是「文件夹删除」
    // （会建议清掉远端的包）：这一行干脆不进表。
    expect(detail.rowOf('Docs'), isNull);
    expect(
      detail.plan!.rows.map((row) => row.rootRelPath),
      isNot(contains('Docs')),
    );
    expect(detail.plan!.deleteCount, 1); // 只剩 Gone 那条真删除
    detail.dispose();
  });
}
