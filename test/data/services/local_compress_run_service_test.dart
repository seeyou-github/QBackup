import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/archive/archive_engine.dart';
import 'package:qbackup/data/local/compress_task_snapshot_store.dart';
import 'package:qbackup/data/services/local_compress_run_service.dart';
import 'package:qbackup/data/verify/hash.dart';
import 'package:qbackup/domain/models/archive.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/compress_task_snapshot.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/planning/compress_task_planner.dart';
import 'package:qbackup/domain/run/cancellation.dart';
import 'package:qbackup/domain/scanning/local_scanner.dart';

/// 记录每次压缩请求，用来断言「只重压该重压的根」。
class _RecordingEngine implements ArchiveEngine {
  _RecordingEngine(this._inner);

  final ArchiveEngine _inner;
  final List<ZipRequest> requests = [];

  @override
  Stream<ArchiveProgress> createZip(
    ZipRequest request, {
    CancellationToken? cancel,
  }) {
    requests.add(request);
    return _inner.createZip(request, cancel: cancel);
  }

  @override
  Future<bool> test(String zipPath, {String? password}) =>
      _inner.test(zipPath, password: password);

  @override
  Future<void> extract(String zipPath, String destDir, {String? password}) =>
      _inner.extract(zipPath, destDir, password: password);

  @override
  Future<List<ArchiveEntry>> list(String zipPath, {String? password}) =>
      _inner.list(zipPath, password: password);
}

void main() {
  late Directory root;
  late _RecordingEngine engine;
  late CompressTaskSnapshotStore store;
  late LocalCompressRunService service;
  late Task task;
  const planner = CompressTaskPlanner();

  String outPath(String name) => '${root.path}/out/$name';

  Future<Map<String, FsEntry>> scan() async =>
      (await const LocalScanner().scan('${root.path}/src')).entries;

  Map<String, ArchiveStat> archiveStats() {
    final dir = Directory('${root.path}/out');
    if (!dir.existsSync()) return const {};
    return {
      for (final file in dir.listSync().whereType<File>())
        file.uri.pathSegments.last: ArchiveStat(
          size: file.lengthSync(),
          modified: file.statSync().modified,
        ),
    };
  }

  CompressTaskPlan plan(
    Map<String, FsEntry> entries,
    CompressTaskSnapshot? snapshot,
  ) => planner.plan(
    config: task.compress!,
    checksum: task.checksum,
    entries: entries,
    previous: snapshot,
    archives: archiveStats(),
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('qbackup-compress-task');
    for (final name in ['Docs', 'Pics']) {
      await Directory('${root.path}/src/$name').create(recursive: true);
    }
    await File('${root.path}/src/Docs/a.txt').writeAsString('doc-a');
    await File('${root.path}/src/Docs/b.txt').writeAsString('doc-b');
    await File('${root.path}/src/Pics/p.txt').writeAsString('pic');
    await Directory('${root.path}/out').create(recursive: true);

    engine = _RecordingEngine(DartArchiveEngine(useIsolate: false));
    store = await CompressTaskSnapshotStore.open(
      '${root.path}/state/compress.sqlite',
    );
    service = LocalCompressRunService(engine: engine, store: store);

    task = Task(
      id: 't-compress',
      name: '压缩',
      direction: SyncDirection.localToRemoteCopy,
      mode: TransferMode.compress,
      checksum: ChecksumPolicy.md5,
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
    // 先关掉 sqlite：Windows 上文件被占用时整个临时目录都删不掉。
    await store.close();
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('首次执行：每个一级子文件夹一个 zip，快照记下文件与压缩包校验值', () async {
    final entries = await scan();
    final first = plan(entries, null);
    expect(first.compressCount, 2);

    final result = await service.run(
      task: task,
      plan: first,
      entries: entries,
      snapshot: CompressTaskSnapshot.empty,
    );

    expect(result.ok, isTrue);
    expect(result.writtenCount, 2);
    expect(File(outPath('Docs.zip')).existsSync(), isTrue);
    expect(File(outPath('Pics.zip')).existsSync(), isTrue);

    final snapshot = await store.load(task.id);
    expect(snapshot, isNotNull);
    expect(snapshot!.files.keys, containsAll(['Docs/a.txt', 'Pics/p.txt']));
    expect(snapshot.files['Docs/a.txt']!.checksum, isNotEmpty);
    expect(
      snapshot.archives['Docs.zip']!.size,
      File(outPath('Docs.zip')).lengthSync(),
    );
    expect(
      snapshot.archives['Docs.zip']!.checksum,
      await hashFile(outPath('Docs.zip'), ChecksumPolicy.md5),
    );

    // 再比对一次：什么都不用做。
    final second = plan(await scan(), snapshot);
    expect(second.hasWork, isFalse);
    expect(
      second.rows.map((row) => row.status),
      everyElement(CompressRowStatus.unchanged),
    );
  });

  test('源文件读不了：结果带上具体文件与原因', () async {
    final entries = await scan();
    final first = plan(entries, null);
    // 扫描之后把源文件删掉，压缩时打不开：等价于「被别的程序独占」。
    File('${root.path}/src/Docs/a.txt').deleteSync();

    final result = await service.run(
      task: task,
      plan: first,
      entries: entries,
      snapshot: CompressTaskSnapshot.empty,
    );

    final failed = result.failed.single;
    expect(failed.rootRelPath, 'Docs');
    expect(failed.ok, isFalse);
    expect(failed.errorCode, 'archive.io');
    expect(failed.errorPath, endsWith('a.txt'));
    expect(failed.errorMessage, isNotEmpty);
    // 一个包失败不影响另一个根：Pics 照常出包。
    expect(File(outPath('Pics.zip')).existsSync(), isTrue);
  });

  test('一个根压失败：记下原因后继续下一个根，成功的根立即落盘', () async {
    // 再多造一个根，排在出错的 Docs 之后，验证「继续执行下一个」。
    await Directory('${root.path}/src/Zed').create(recursive: true);
    await File('${root.path}/src/Zed/z.txt').writeAsString('zed');

    final entries = await scan();
    final first = plan(entries, null);
    expect(first.compressCount, 3);

    // 扫描之后把 Docs 的源文件删掉：这一个根必然失败。
    File('${root.path}/src/Docs/a.txt').deleteSync();

    final result = await service.run(
      task: task,
      plan: first,
      entries: entries,
      snapshot: CompressTaskSnapshot.empty,
    );

    expect(result.ok, isFalse);
    expect(result.failed.single.rootRelPath, 'Docs');
    // 失败之后照常处理下一个一级子文件夹。
    expect(result.items.map((item) => item.rootRelPath).toList(), [
      'Docs',
      'Pics',
      'Zed',
    ]);
    expect(File(outPath('Pics.zip')).existsSync(), isTrue);
    expect(File(outPath('Zed.zip')).existsSync(), isTrue);

    // 成功的根已经写进快照，失败的那一行不会留下半截记录。
    final saved = (await store.load(task.id))!;
    expect(saved.archives.keys, containsAll(['Pics.zip', 'Zed.zip']));
    expect(saved.archives.containsKey('Docs.zip'), isFalse);
  });

  test('散文件复制失败：记录失败后继续压后面的根', () async {
    await File('${root.path}/src/note.txt').writeAsString('note');
    await Directory('${root.path}/src/zed').create(recursive: true);
    await File('${root.path}/src/zed/z.txt').writeAsString('zed');
    // 目标位置被一个目录占住：复制这个散文件必然失败。
    await Directory('${root.path}/out/note.txt').create(recursive: true);

    final entries = await scan();
    final first = plan(entries, null);

    final result = await service.run(
      task: task,
      plan: first,
      entries: entries,
      snapshot: CompressTaskSnapshot.empty,
    );

    final failed = result.failed.single;
    expect(failed.rootRelPath, 'note.txt');
    expect(failed.errorCode, 'compress.copyFailed');
    // 复制失败同样不中断后面的根。
    expect(File(outPath('zed.zip')).existsSync(), isTrue);
    final saved = (await store.load(task.id))!;
    expect(saved.archives.keys, contains('zed.zip'));
    expect(saved.copies.containsKey('note.txt'), isFalse);
  });

  test('同一行里后一组包失败：先压好的组已经落盘，下次只补没压成的那组', () async {
    await Directory('${root.path}/src/Docs/Hot').create(recursive: true);
    await File('${root.path}/src/Docs/Hot/h.txt').writeAsString('hot');
    task = task.copyWith(
      compress: CompressConfig(
        outputPath: '${root.path}/out',
        roots: const [RootSelection(relPath: 'Docs')],
        highFreq: const HighFreqSpec(paths: ['Docs/Hot']),
      ),
    );

    final entries = await scan();
    final first = plan(entries, null);
    final docs = first.rows.firstWhere((row) => row.rootRelPath == 'Docs');
    // 普通包先压、高频包后压：要让「后面的组」失败才有意义。
    expect(docs.rebuildArtifacts.map((artifact) => artifact.name).toList(), [
      'Docs.zip',
      'Docs_hot.zip',
    ]);

    // 扫描之后把高频文件删掉：普通包能压成，高频包打不开。
    File('${root.path}/src/Docs/Hot/h.txt').deleteSync();

    final result = await service.run(
      task: task,
      plan: first,
      entries: entries,
      snapshot: CompressTaskSnapshot.empty,
    );

    expect(result.ok, isFalse);
    expect(result.failed.single.rootRelPath, 'Docs');
    expect(File(outPath('Docs.zip')).existsSync(), isTrue);
    expect(File(outPath('Docs_hot.zip')).existsSync(), isFalse);

    // 先压好的普通包连同它的文件基准已经写进快照。
    final saved = (await store.load(task.id))!;
    expect(saved.archives.keys, contains('Docs.zip'));
    expect(saved.archives.containsKey('Docs_hot.zip'), isFalse);
    expect(saved.files.keys, contains('Docs/a.txt'));

    // 下一次比对只补没压成的高频包，普通包不重压。
    await File('${root.path}/src/Docs/Hot/h.txt').writeAsString('hot');
    final next = plan(await scan(), saved);
    final nextDocs = next.rows.firstWhere((row) => row.rootRelPath == 'Docs');
    expect(
      nextDocs.rebuildArtifacts.map((artifact) => artifact.name).toList(),
      ['Docs_hot.zip'],
    );
  });

  test('源文件被删除：压缩后快照里不再留着它，下一轮不会反复判成待压缩', () async {
    final entries = await scan();
    await service.run(
      task: task,
      plan: plan(entries, null),
      entries: entries,
      snapshot: CompressTaskSnapshot.empty,
    );
    final snapshot = (await store.load(task.id))!;
    expect(snapshot.files.keys, contains('Docs/b.txt'));

    // 删掉一个文件：Docs 变成「已变更」，重新压一次。
    await File('${root.path}/src/Docs/b.txt').delete();
    final next = plan(await scan(), snapshot);
    final docs = next.rows.firstWhere((row) => row.rootRelPath == 'Docs');
    expect(docs.status, CompressRowStatus.modified);
    expect(docs.changes.single.status, CompressFileChangeStatus.deleted);

    await service.run(
      task: task,
      plan: next,
      entries: await scan(),
      snapshot: snapshot,
    );

    // 被删掉的文件不该留在快照里：否则下一轮又会算成「有删除」，永远压不完。
    final updated = (await store.load(task.id))!;
    expect(updated.files.containsKey('Docs/b.txt'), isFalse);
    expect(plan(await scan(), updated).hasWork, isFalse);
  });

  test('只重压有变动的根，另一个根不动', () async {
    final entries = await scan();
    await service.run(
      task: task,
      plan: plan(entries, null),
      entries: entries,
      snapshot: CompressTaskSnapshot.empty,
    );
    engine.requests.clear();

    await File('${root.path}/src/Docs/a.txt').writeAsString('doc-a-v2');
    final snapshot = await store.load(task.id);
    final next = plan(await scan(), snapshot);
    expect(
      next.rows.firstWhere((row) => row.rootRelPath == 'Docs').status,
      CompressRowStatus.modified,
    );
    expect(
      next.rows.firstWhere((row) => row.rootRelPath == 'Pics').action,
      CompressRowAction.none,
    );

    await service.run(
      task: task,
      plan: next,
      entries: await scan(),
      snapshot: snapshot!,
    );

    expect(engine.requests, hasLength(1));
    expect(engine.requests.single.outputPath, outPath('Docs.zip'));
    final updated = await store.load(task.id);
    expect(
      updated!.archives['Docs.zip']!.checksum,
      isNot(snapshot.archives['Docs.zip']!.checksum),
    );
    expect(
      updated.archives['Pics.zip']!.checksum,
      snapshot.archives['Pics.zip']!.checksum,
    );
  });

  test('一级子文件夹被删：压缩包一起删掉，快照里也不再保留', () async {
    final entries = await scan();
    await service.run(
      task: task,
      plan: plan(entries, null),
      entries: entries,
      snapshot: CompressTaskSnapshot.empty,
    );

    await Directory('${root.path}/src/Pics').delete(recursive: true);
    final snapshot = await store.load(task.id);
    final next = plan(await scan(), snapshot);
    final deleted = next.rows.firstWhere((row) => row.rootRelPath == 'Pics');
    expect(deleted.status, CompressRowStatus.folderDeleted);
    expect(deleted.action, CompressRowAction.deleteArchive);

    await service.run(
      task: task,
      plan: next,
      entries: await scan(),
      snapshot: snapshot!,
    );

    expect(File(outPath('Pics.zip')).existsSync(), isFalse);
    final updated = await store.load(task.id);
    expect(updated!.archives.containsKey('Pics.zip'), isFalse);
    expect(
      updated.files.keys.where((path) => path.startsWith('Pics/')),
      isEmpty,
    );
  });

  test('压缩包被手动删掉：重新压缩补齐', () async {
    final entries = await scan();
    await service.run(
      task: task,
      plan: plan(entries, null),
      entries: entries,
      snapshot: CompressTaskSnapshot.empty,
    );

    await File(outPath('Docs.zip')).delete();
    final snapshot = await store.load(task.id);
    final next = plan(await scan(), snapshot);
    expect(
      next.rows.firstWhere((row) => row.rootRelPath == 'Docs').action,
      CompressRowAction.recompress,
    );

    await service.run(
      task: task,
      plan: next,
      entries: await scan(),
      snapshot: snapshot!,
    );
    expect(File(outPath('Docs.zip')).existsSync(), isTrue);
  });

  test('压缩包被改名（后缀变了）：旧包删掉，新包补上', () async {
    final entries = await scan();
    await service.run(
      task: task,
      plan: plan(entries, null),
      entries: entries,
      snapshot: CompressTaskSnapshot.empty,
    );

    // 换成加密范围后产物名带 _enc，旧包属于「过期产物」。
    final config = task.compress!;
    task = task.copyWith(
      compress: CompressConfig(
        outputPath: config.outputPath,
        roots: const [
          RootSelection(relPath: 'Docs', encrypt: ZipEncryptScope.all),
          RootSelection(relPath: 'Pics'),
        ],
        password: const PasswordSpec(hash: 'x', hint: null),
      ),
    );
    final snapshot = await store.load(task.id);
    final next = plan(await scan(), snapshot);
    final docs = next.rows.firstWhere((row) => row.rootRelPath == 'Docs');
    expect(docs.staleArchives, ['Docs.zip']);
    expect(docs.artifacts.single.name, 'Docs_enc.zip');

    await service.run(
      task: task,
      plan: next,
      entries: await scan(),
      snapshot: snapshot!,
      password: 'secret',
    );

    expect(File(outPath('Docs.zip')).existsSync(), isFalse);
    expect(File(outPath('Docs_enc.zip')).existsSync(), isTrue);
  });

  test('快照每完成一行就落盘，取消后已完成的行不会重做', () async {
    final entries = await scan();
    final snapshot = await store.load(task.id);
    expect(snapshot, isNull);

    final first = plan(entries, null);
    final cancel = CancellationToken();
    final results = <CompressItemResult>[];
    await service.run(
      task: task,
      plan: first,
      entries: entries,
      snapshot: CompressTaskSnapshot.empty,
      cancel: cancel,
      onItem: (index, result) {
        results.add(result);
        // 第一行做完就取消：第二行不该被执行。
        cancel.cancel();
      },
    );

    expect(results, hasLength(1));
    final after = await store.load(task.id);
    expect(after!.archives.keys, ['Docs.zip']);
    expect(File(outPath('Pics.zip')).existsSync(), isFalse);
  });

  test('大小与修改时间档：快照不写摘要，只记大小与时间', () async {
    task = task.copyWith(checksum: ChecksumPolicy.size);
    final entries = await scan();
    await service.run(
      task: task,
      plan: plan(entries, null),
      entries: entries,
      snapshot: CompressTaskSnapshot.empty,
    );

    final snapshot = (await store.load(task.id))!;
    expect(snapshot.checksumPolicy, 'size');
    expect(snapshot.files['Docs/a.txt']!.checksum, isEmpty);
    expect(snapshot.files['Docs/a.txt']!.modified, isNotNull);
    expect(snapshot.archives['Docs.zip']!.checksum, isEmpty);
    expect(snapshot.archives['Docs.zip']!.modified, isNotNull);
    // 这一档不该有活儿：大小与时间都没变。
    expect(plan(await scan(), snapshot).hasWork, isFalse);
  });

  test('大小与修改时间档：内容与大小不变、只改 mtime 也算修改', () async {
    task = task.copyWith(checksum: ChecksumPolicy.size);
    final entries = await scan();
    await service.run(
      task: task,
      plan: plan(entries, null),
      entries: entries,
      snapshot: CompressTaskSnapshot.empty,
    );
    final snapshot = (await store.load(task.id))!;

    final file = File('${root.path}/src/Docs/a.txt');
    final stat = await file.stat();
    await file.setLastModified(stat.modified.add(const Duration(minutes: 5)));

    final next = plan(await scan(), snapshot);
    final docs = next.rows.firstWhere((row) => row.rootRelPath == 'Docs');
    expect(docs.status, CompressRowStatus.modified);
    expect(docs.action, CompressRowAction.compress);
    expect(
      next.rows.firstWhere((row) => row.rootRelPath == 'Pics').action,
      CompressRowAction.none,
    );

    engine.requests.clear();
    await service.run(
      task: task,
      plan: next,
      entries: await scan(),
      snapshot: snapshot,
    );
    expect(engine.requests.single.outputPath, outPath('Docs.zip'));
  });
}
