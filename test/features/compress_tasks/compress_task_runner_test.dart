import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/data/archive/archive_engine.dart';
import 'package:qbackup/data/local/compress_task_snapshot_store.dart';
import 'package:qbackup/data/services/local_compress_run_service.dart';
import 'package:qbackup/data/verify/hash.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/compress_task_snapshot.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';
import 'package:qbackup/domain/scanning/local_scanner.dart';
import 'package:qbackup/features/compress_tasks/application/compress_task_runner.dart';
import 'package:qbackup/features/tasks/application/task_run_result.dart';

/// 卡片上的「执行」必须和详情页顶部那个按钮走同一条链路。
///
/// 这里盯的就是当初出问题的地方：源目录里没变的一级子文件夹不能被重压，
/// 压完快照要跟上（否则进详情页还是「已变更」）。
void main() {
  late Directory root;
  late CompressTaskSnapshotStore store;
  late Task task;
  late ProviderContainer container;
  late Completer<void>? scanGate;
  late Completer<void>? scanStarted;

  /// Pics 的包是「历史产物」：没变的话执行完必须一个字节都不差。
  const picsZipContent = 'PIC-ORIGINAL-ZIP';

  Future<Map<String, FsEntry>> scan(String path) async {
    final gate = scanGate;
    final started = scanStarted;
    if (started != null && !started.isCompleted) started.complete();
    if (gate != null) await gate.future;
    return (await const LocalScanner().scan(path)).entries;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('qbackup-card-run');
    for (final name in ['Docs', 'Pics']) {
      await Directory('${root.path}/src/$name').create(recursive: true);
    }
    await Directory('${root.path}/out').create(recursive: true);
    await File('${root.path}/src/Docs/a.txt').writeAsString('doc-a');
    await File('${root.path}/src/Pics/p.txt').writeAsString('pic');
    await File('${root.path}/out/Docs.zip').writeAsString('x');
    await File('${root.path}/out/Pics.zip').writeAsString(picsZipContent);

    store = CompressTaskSnapshotStore('${root.path}/state');
    final picsFile = File('${root.path}/src/Pics/p.txt');
    final picsZip = File('${root.path}/out/Pics.zip');
    final picsZipStat = await picsZip.stat();
    // Docs 的文件大小和快照对不上 = 已变更；Pics 大小与时间都对得上 = 无变化。
    await store.save(
      't1',
      CompressTaskSnapshot(
        files: {
          'Docs/a.txt': const SnapshotFile(size: 0, checksum: ''),
          'Pics/p.txt': SnapshotFile(
            size: picsFile.lengthSync(),
            modified: picsFile.lastModifiedSync(),
            checksum: '',
          ),
        },
        archives: {
          'Docs.zip': const SnapshotArchive(
            name: 'Docs.zip',
            rootRelPath: 'Docs',
            size: 1,
            checksum: '',
          ),
          'Pics.zip': SnapshotArchive(
            name: 'Pics.zip',
            rootRelPath: 'Pics',
            size: picsZipStat.size,
            modified: picsZipStat.modified,
            checksum: '',
          ),
        },
        checksumPolicy: ChecksumPolicy.size.name,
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

    container = ProviderContainer(
      overrides: [
        compressTaskSnapshotStoreProvider.overrideWith((ref) async => store),
        localCompressRunServiceProvider.overrideWith(
          (ref) async => LocalCompressRunService(
            engine: DartArchiveEngine(useIsolate: false),
            store: store,
          ),
        ),
        globalExcludesProvider.overrideWith(
          (ref) async => const ExcludeRuleSet(),
        ),
        compressScanProvider.overrideWithValue(scan),
        compressBatchHasherProvider.overrideWithValue(
          (paths, policy) async => {
            for (final path in paths) path: await hashFile(path, policy),
          },
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    scanGate = null;
    scanStarted = null;
    try {
      if (await root.exists()) await root.delete(recursive: true);
    } on FileSystemException {
      // Windows 上偶尔还有句柄没释放，留着临时目录不影响结论。
    }
  });

  test('只压有变动的一级子文件夹，没变的包一个字节都不动', () async {
    final result = await container
        .read(compressTaskRunnerProvider.notifier)
        .run(task);

    expect(result, isNotNull);
    expect(result!.outcome, TaskRunOutcome.success);
    expect(result.bytes, greaterThan(0));
    // Docs 变了：包被重新生成（不再是那个占位用的 'x'）。
    expect(File('${root.path}/out/Docs.zip').lengthSync(), greaterThan(1));
    // Pics 没变：包原封不动，没有被重压一遍。
    expect(
      File('${root.path}/out/Pics.zip').readAsBytesSync(),
      picsZipContent.codeUnits,
    );

    // 快照跟上：下次进详情页不会再把 Docs 判成「已变更」。
    final snapshot = await store.load('t1');
    expect(snapshot!.archives['Docs.zip']!.size, greaterThan(1));
    expect(snapshot.archives['Pics.zip']!.size, picsZipContent.length);
  });

  test('没有任何变动时不动任何包，结论是成功（无变更）', () async {
    // 先执行一轮，把 Docs 也压成「已对齐」状态。
    final runner = container.read(compressTaskRunnerProvider.notifier);
    await runner.run(task);
    final docsZip = File('${root.path}/out/Docs.zip');
    final docsBytes = docsZip.readAsBytesSync();

    final again = await runner.run(task);

    expect(again!.outcome, TaskRunOutcome.success);
    expect(again.bytes, 0);
    expect(docsZip.readAsBytesSync(), docsBytes);
    expect(
      File('${root.path}/out/Pics.zip').readAsBytesSync(),
      picsZipContent.codeUnits,
    );
  });

  test('执行中能停下，结论是已取消', () async {
    scanGate = Completer<void>();
    scanStarted = Completer<void>();
    final runner = container.read(compressTaskRunnerProvider.notifier);

    final running = runner.run(task);
    await scanStarted!.future;
    expect(container.read(compressTaskRunnerProvider).busy, isTrue);

    runner.cancel();
    expect(container.read(compressTaskRunnerProvider).cancelling, isTrue);
    scanGate!.complete();

    final result = await running;
    expect(result!.outcome, TaskRunOutcome.cancelled);
    // 收尾后回到空闲：卡片上的按钮要能再点。
    expect(container.read(compressTaskRunnerProvider).busy, isFalse);
  });

  test('同一时间只允许一条压缩任务在跑', () async {
    scanGate = Completer<void>();
    scanStarted = Completer<void>();
    final runner = container.read(compressTaskRunnerProvider.notifier);

    final first = runner.run(task);
    await scanStarted!.future;
    // 第二条直接拒绝，不会插进来抢执行器。
    expect(await runner.run(task), isNull);

    scanGate!.complete();
    await first;
  });
}
