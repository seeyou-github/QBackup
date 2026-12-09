import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/data/archive/archive_engine.dart';
import 'package:qbackup/data/local/compress_task_snapshot_store.dart';
import 'package:qbackup/data/repos/run_repository.dart';
import 'package:qbackup/data/repos/task_repository.dart';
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
import 'package:qbackup/domain/rules/rule_codec.dart';
import 'package:qbackup/domain/scanning/local_scanner.dart';
import 'package:qbackup/features/compress_tasks/application/compress_task_runner.dart';
import 'package:qbackup/features/tasks/application/task_run_result.dart';

import '../../support/tmp_config.dart';

/// 卡片上的「执行」必须和详情页顶部那个按钮走同一条链路。
///
/// 这里盯的就是当初出问题的地方：源目录里没变的一级子文件夹不能被重压，
/// 压完快照要跟上（否则进详情页还是「已变更」）。
void main() {
  late Directory root;
  late CompressTaskSnapshotStore store;
  late Task task;
  late ProviderContainer container;
  // 只在需要卡住扫描的用例里赋值；其余用例保持 null（不 late，否则没赋值的
  // 用例一读就抛 LateInitializationError，扫描会静默失败）。
  Completer<void>? scanGate;
  Completer<void>? scanStarted;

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
    await resetTmpConfig();
    root = await Directory.systemTemp.createTemp('qbackup-card-run');
    for (final name in ['Docs', 'Pics']) {
      await Directory('${root.path}/src/$name').create(recursive: true);
    }
    await Directory('${root.path}/out').create(recursive: true);
    await File('${root.path}/src/Docs/a.txt').writeAsString('doc-a');
    await File('${root.path}/src/Pics/p.txt').writeAsString('pic');
    await File('${root.path}/out/Docs.zip').writeAsString('x');
    await File('${root.path}/out/Pics.zip').writeAsString(picsZipContent);

    store = await CompressTaskSnapshotStore.open(
      '${root.path}/state/compress.sqlite',
    );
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
    // runs.task_id 外键指向 tasks：历史记录要落库，任务本身得先在库里。
    await TaskRepository(tmpTasks()).insert(task);

    container = ProviderContainer(
      overrides: [
        // 运行历史要真的落库：卡片执行必须和详情页一样往进度页里记一条。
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

    // 历史也写进去了：只有真动过的包才进明细（Pics 没动就不该出现）。
    final runs = RunRepository.inDirectory(await tmpRunDirectory());
    addTearDown(runs.dispose);
    final record = (await runs.listRecent()).single;
    expect(record.taskId, 't1');
    expect(record.status, RunStatus.success);
    expect(record.finishedAt, isNotNull);
    final items = {
      for (final item in await runs.listItems(record.id)) item.relPath: item,
    };
    expect(items.keys, ['Docs.zip']);
    expect(items['Docs.zip']!.action, RunItemAction.modify);
    expect(items['Docs.zip']!.status, RunItemStatus.ok);
  });

  test('没有任何变动时不动任何包，结论是成功（无变更）', () async {
    // 先执行一轮，把 Docs 也压成「已对齐」状态。
    final runner = container.read(compressTaskRunnerProvider.notifier);
    await runner.run(task);
    final docsZip = File('${root.path}/out/Docs.zip');
    final docsBytes = docsZip.readAsBytesSync();
    final runs = RunRepository.inDirectory(await tmpRunDirectory());
    addTearDown(runs.dispose);
    final firstRun = (await runs.listRecent()).single;
    final firstItems = (await runs.listItems(firstRun.id)).length;

    final again = await runner.run(task);

    expect(again!.outcome, TaskRunOutcome.success);
    expect(again.bytes, 0);
    expect(docsZip.readAsBytesSync(), docsBytes);
    expect(
      File('${root.path}/out/Pics.zip').readAsBytesSync(),
      picsZipContent.codeUnits,
    );

    // 没有待处理的行时连历史都不新增：这次点击什么都没做，历史里留一条
    // 「0 个压缩包」的空记录只是噪音（卡片上的「执行成功 · 无变更」已经
    // 是反馈了）。
    final records = await runs.listRecent();
    expect(records, hasLength(1));
    expect(records.single.id, firstRun.id);
    expect((await runs.listItems(firstRun.id)).length, firstItems);
  });

  test('加密任务但没有加密产物变动：不索取口令', () async {
    // Pics 没变但被标成加密：整条任务开了加密，这次却没有加密产物要重建。
    task = task.copyWith(
      compress: CompressConfig(
        outputPath: task.compress!.outputPath,
        roots: const [
          RootSelection(relPath: 'Docs'),
          RootSelection(relPath: 'Pics', encrypt: ZipEncryptScope.all),
        ],
        // 加密后缀留空：只改加密范围、不改包名。否则旧包会变成「待清理」
        // 而触发重建，就不是「没变动」的用例了。
        encryptedSuffix: '',
        password: const PasswordSpec(hash: 'x'),
      ),
    );
    var asks = 0;

    final result = await container
        .read(compressTaskRunnerProvider.notifier)
        .run(
          task,
          requestPassword: () async {
            asks++;
            return 'secret';
          },
        );

    expect(result!.outcome, TaskRunOutcome.success);
    expect(asks, 0);
  });

  test('有加密产物变动：扫描比对完成后才索取口令', () async {
    scanStarted = Completer<void>();
    task = task.copyWith(
      compress: CompressConfig(
        outputPath: task.compress!.outputPath,
        roots: const [
          RootSelection(relPath: 'Docs', encrypt: ZipEncryptScope.all),
          RootSelection(relPath: 'Pics'),
        ],
        encryptedSuffix: '',
        password: const PasswordSpec(hash: 'x'),
      ),
    );
    var asks = 0;

    final result = await container
        .read(compressTaskRunnerProvider.notifier)
        .run(
          task,
          requestPassword: () async {
            // 口令框是在 load()（含扫描）之后才弹的，不是一点击就问。
            expect(scanStarted!.isCompleted, isTrue);
            asks++;
            return 'secret';
          },
        );

    expect(result!.outcome, TaskRunOutcome.success);
    expect(asks, 1);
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

  test('暂停后卡片留着并给「继续」，继续时只压有变动的包', () async {
    scanGate = Completer<void>();
    scanStarted = Completer<void>();
    final runner = container.read(compressTaskRunnerProvider.notifier);

    final running = runner.run(task);
    await scanStarted!.future;
    runner.pause();
    // 暂停和取消一样要等当前动作收尾：这期间先给「正在暂停」，而不是「正在取消」。
    final pausing = container.read(compressTaskRunnerProvider);
    expect(pausing.pausing, isTrue);
    expect(pausing.cancelling, isFalse);
    scanGate!.complete();

    final paused = await running;
    expect(paused!.outcome, TaskRunOutcome.paused);

    // 卡片不能消失：「继续」就在这张卡上；但也不再算「忙」，别的任务能启动。
    final state = container.read(compressTaskRunnerProvider);
    expect(state.paused, isTrue);
    expect(state.visible, isTrue);
    expect(state.busy, isFalse);
    expect(state.task?.id, 't1');
    // 暂停在比对阶段：一个包都没碰。
    expect(File('${root.path}/out/Docs.zip').readAsBytesSync(), 'x'.codeUnits);

    // 继续：重新比对后只压有变动的行（Pics 没变，一个字节都不动）。
    scanGate = null;
    final resumed = await runner.resume();
    expect(resumed!.outcome, TaskRunOutcome.success);
    expect(File('${root.path}/out/Docs.zip').lengthSync(), greaterThan(1));
    expect(
      File('${root.path}/out/Pics.zip').readAsBytesSync(),
      picsZipContent.codeUnits,
    );
    // 收尾后卡片撤掉。
    expect(container.read(compressTaskRunnerProvider).visible, isFalse);
  });

  test('运行中发布整条任务的总进度，收尾后回到空闲', () async {
    scanGate = Completer<void>();
    scanStarted = Completer<void>();
    final runner = container.read(compressTaskRunnerProvider.notifier);

    final running = runner.run(task);
    await scanStarted!.future;
    // 比对阶段：进度按「已比对项/总项」报，界面据此显示扫描阶段。
    final inspecting = container.read(compressTaskRunnerProvider);
    expect(inspecting.running, isTrue);
    expect(inspecting.taskName, task.name);
    expect(inspecting.phase, CompressRunPhase.inspecting);
    expect(inspecting.total, greaterThan(0));
    expect(inspecting.done, 0);

    scanGate!.complete();
    await running;
    // 跑完不再对外报运行态：卡片上的按钮要能再点。
    expect(container.read(compressTaskRunnerProvider).running, isFalse);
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
