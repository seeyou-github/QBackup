import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/data/archive/archive_engine.dart';
import 'package:qbackup/data/local/compress_task_snapshot_store.dart';
import 'package:qbackup/data/services/local_compress_run_service.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/compress_task_snapshot.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/planning/compress_task_planner.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';
import 'package:qbackup/features/compress_tasks/application/compress_task_detail_controller.dart';
import 'package:qbackup/features/compress_tasks/presentation/compress_task_detail_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/localization_delegates.dart';

/// 内存快照：widget 测试的 fake async 里不适合做文件读写。
class _MemoryStore extends CompressTaskSnapshotStore {
  _MemoryStore(this.snapshot) : super('');

  CompressTaskSnapshot? snapshot;

  @override
  Future<CompressTaskSnapshot?> load(String taskId) async => snapshot;

  @override
  Future<void> save(String taskId, CompressTaskSnapshot value) async {
    snapshot = value;
  }
}

Task _task({ZipEncryptScope scope = ZipEncryptScope.none}) => Task(
  id: 't1',
  name: '压缩任务',
  direction: SyncDirection.localToRemoteCopy,
  mode: TransferMode.compress,
  checksum: ChecksumPolicy.md5,
  local: const LocalRoot.path('/data/src'),
  compress: CompressConfig(
    outputPath: '/data/out',
    roots: [RootSelection(relPath: 'Docs', encrypt: scope)],
  ),
  remote: const LocalTarget(path: '/data/out'),
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 1),
);

Map<String, FsEntry> _entries({int docSize = 5}) {
  final when = DateTime.utc(2026, 1, 1);
  FsEntry file(String path, int size) =>
      FsEntry(path: path, isDirectory: false, size: size, modified: when);
  return {
    for (final dir in ['Docs', 'Pics', 'New', 'Gone'])
      dir: FsEntry(path: dir, isDirectory: true),
    'Docs/a.txt': file('Docs/a.txt', docSize),
    'Pics/p.txt': file('Pics/p.txt', 3),
    'New/n.txt': file('New/n.txt', 3),
  };
}

CompressTaskSnapshot _snapshot() => CompressTaskSnapshot(
  checksumPolicy: 'md5',
  files: {
    'Docs/a.txt': SnapshotFile(
      size: 1,
      modified: DateTime.utc(2026, 1, 1),
      checksum: 'old',
    ),
    'Pics/p.txt': SnapshotFile(
      size: 3,
      modified: DateTime.utc(2026, 1, 1),
      checksum: 'old',
    ),
    'Gone/g.txt': SnapshotFile(
      size: 3,
      modified: DateTime.utc(2026, 1, 1),
      checksum: 'old',
    ),
  },
  archives: {
    'Docs.zip': SnapshotArchive(
      name: 'Docs.zip',
      rootRelPath: 'Docs',
      size: 1,
      checksum: '',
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
);

CompressTaskDetailController _controller({
  CompressTaskSnapshot? snapshot,
  Map<String, ArchiveStat> archives = const {
    'Docs.zip': ArchiveStat(size: 1),
    'Gone.zip': ArchiveStat(size: 1),
  },
  Task? task,
}) => CompressTaskDetailController(
  task: task ?? _task(),
  snapshotStore: _MemoryStore(snapshot),
  // 页面测试不触发执行，引擎不会被真正用上。
  runService: LocalCompressRunService(
    engine: DartArchiveEngine(useIsolate: false),
    store: _MemoryStore(null),
  ),
  globalExcludes: const ExcludeRuleSet(),
  // 列一级子项必须注入：默认实现走真实 dart:io，而 testWidgets 的 FakeAsync
  // 里真实 IO 不会完成，测试会一直等到 10 分钟超时。
  topLevels: (_) async => const ['Docs', 'Pics', 'New', 'Gone'],
  scan: (_) async => _entries(),
  archiveStats: (_, _) async => archives,
  hasher: (_, _) async => 'hash',
);

void main() {
  Future<void> pump(
    WidgetTester tester,
    CompressTaskDetailController controller, {
    Size size = const Size(1280, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: CompressTaskDetailPage(task: _task(), controller: controller),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('表格按快照标出状态、压缩包与操作', (tester) async {
    final controller = _controller(snapshot: _snapshot());
    await controller.load();
    await pump(tester, controller);

    expect(find.text('已变更'), findsOneWidget); // Docs：文件大小变了
    expect(find.text('压缩包被删'), findsOneWidget); // Pics：包不在
    expect(find.text('新增'), findsOneWidget); // New：没有快照
    expect(find.text('文件夹删除'), findsOneWidget); // Gone：目录没了

    expect(find.text('重新压缩'), findsOneWidget);
    expect(find.text('删除压缩包'), findsOneWidget);
    expect(find.text('待压缩 3 · 待删除 1'), findsOneWidget);
    expect(
      find.byKey(const Key('compress-detail-open-source')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('compress-detail-open-archive')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('compress-detail-redetect')), findsOneWidget);

    // 新增 / 已变更 / 已删除 统一用错误色（红）。
    final scheme = Theme.of(tester.element(find.text('新增'))).colorScheme;
    for (final label in ['新增', '已变更', '文件夹删除']) {
      final text = tester.widget<Text>(find.text(label));
      expect(text.style?.color, scheme.error, reason: label);
    }
    controller.dispose();
  });

  testWidgets('展开一行只看变动文件', (tester) async {
    final controller = _controller(snapshot: _snapshot());
    await controller.load();
    await pump(tester, controller);

    await tester.tap(find.byKey(const Key('compress-row-toggle-Docs')));
    await tester.pumpAndSettle();

    expect(find.text('变动文件 1 个'), findsOneWidget);
    expect(find.text('Docs/a.txt'), findsOneWidget);

    await tester.tap(find.byKey(const Key('compress-row-toggle-Docs')));
    await tester.pumpAndSettle();
    expect(find.text('Docs/a.txt'), findsNothing);
    controller.dispose();
  });

  testWidgets('首次压缩会说明还没有历史快照', (tester) async {
    final controller = _controller(archives: const {});
    await controller.load();
    await pump(tester, controller);

    expect(find.textContaining('首次压缩'), findsOneWidget);
    expect(find.text('新增'), findsNWidgets(3));
    controller.dispose();
  });

  testWidgets('还没有压缩包的行显示「无」，不显示 0 B 的规划包名', (tester) async {
    final controller = _controller(archives: const {});
    await controller.load();
    await pump(tester, controller);

    // 三个根都还没有包：输出列一律「无」，不该出现 `Xxx.zip [0 B]`。
    expect(find.text('无'), findsNWidgets(3));
    expect(find.textContaining('Docs.zip'), findsNothing);
    expect(find.textContaining('0 B'), findsNothing);
    controller.dispose();
  });

  testWidgets('底部悬浮进度实时更新：每比完一个文件夹就出一行', (tester) async {
    final scanGate = Completer<void>();
    final pendingHashes = <String, Completer<void>>{};
    // 让每个根都恰好有一个「大小相同、时间不同、旧摘要非空」的文件，
    // 这样逐根比对才会真的去读摘要，也才有可观察的中间态。
    final snapshot = CompressTaskSnapshot(
      checksumPolicy: 'md5',
      files: {
        for (final path in ['Docs/a.txt', 'Pics/p.txt', 'New/n.txt'])
          path: SnapshotFile(
            size: path == 'Docs/a.txt' ? 5 : 3,
            modified: DateTime.utc(2025, 12, 31),
            checksum: 'old',
          ),
      },
      archives: const {},
    );
    final controller = CompressTaskDetailController(
      task: _task(),
      snapshotStore: _MemoryStore(snapshot),
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: _MemoryStore(null),
      ),
      topLevels: (_) async => const ['Docs', 'Pics', 'New'],
      scan: (_) async {
        await scanGate.future;
        return _entries();
      },
      archiveStats: (_, _) async => const {},
      hasher: (path, _) async {
        final gate = Completer<void>();
        pendingHashes[path] = gate;
        await gate.future;
        return 'h';
      },
    );

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: CompressTaskDetailPage(task: _task(), controller: controller),
      ),
    );
    await tester.pump();
    unawaited(controller.load());
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }

    // 扫描阶段就有反馈，而且悬浮在底部，不是等全部算完才出现。
    final label = find.byKey(const Key('compress-detail-progress-label'));
    expect(label, findsOneWidget);
    expect(find.text('正在扫描源目录…'), findsOneWidget);
    expect(tester.getBottomLeft(label).dy, greaterThan(800));

    scanGate.complete();
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    expect(find.text('正在与快照对比 0/3'), findsOneWidget);
    // 一行都还没比完：三行都以「扫描中」占位出现，没有真实状态。
    expect(find.text('扫描中…'), findsNWidgets(3));

    // 第一个文件夹比完：这一行就地换成真实状态，计数同步前进。
    pendingHashes['/data/src/Docs/a.txt']!.complete();
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    expect(find.textContaining('正在与快照对比 1/3'), findsOneWidget);
    expect(find.byKey(const Key('compress-row-Docs')), findsOneWidget);
    expect(find.byKey(const Key('compress-row-scanning-Docs')), findsNothing);
    expect(find.byKey(const Key('compress-row-scanning-Pics')), findsOneWidget);

    // 放掉剩余哈希，收尾后进度条消失、三行都在。
    for (var round = 0; round < 4 && controller.loading; round++) {
      final gates = [
        for (final gate in pendingHashes.values)
          if (!gate.isCompleted) gate,
      ];
      for (final gate in gates) {
        gate.complete();
      }
      for (var i = 0; i < 3; i++) {
        await tester.pump();
      }
    }
    expect(controller.loading, isFalse);
    expect(label, findsNothing);
    expect(find.byKey(const Key('compress-row-Docs')), findsOneWidget);
    expect(find.byKey(const Key('compress-row-Pics')), findsOneWidget);
    expect(find.byKey(const Key('compress-row-New')), findsOneWidget);
    controller.dispose();
  });

  testWidgets('进页面先摆出一级子文件夹（操作列扫描中），扫完就地换状态', (tester) async {
    final scanGate = Completer<void>();
    final pendingHashes = <String, Completer<void>>{};
    final controller = CompressTaskDetailController(
      task: _task(),
      snapshotStore: _MemoryStore(null),
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: _MemoryStore(null),
      ),
      topLevels: (_) async => const ['Docs', 'Pics', 'New'],
      scan: (_) async {
        await scanGate.future;
        return _entries();
      },
      archiveStats: (_, _) async => const {},
      hasher: (path, _) async {
        final gate = Completer<void>();
        pendingHashes[path] = gate;
        await gate.future;
        return 'h';
      },
    );

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: CompressTaskDetailPage(task: _task(), controller: controller),
      ),
    );
    await tester.pump();
    unawaited(controller.load());
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }

    // 目录还没扫完，但一级子文件夹已经成行，操作列写「扫描中…」。
    for (final root in ['Docs', 'Pics', 'New']) {
      expect(find.byKey(Key('compress-row-$root')), findsOneWidget);
      expect(find.byKey(Key('compress-row-scanning-$root')), findsOneWidget);
    }
    expect(find.text('扫描中…'), findsNWidgets(3));
    expect(find.text('新增'), findsNothing);

    scanGate.complete();
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    // 逐根比对：第一根还在等摘要，三行都还是占位行，行不消失也不重排。
    expect(find.text('扫描中…'), findsNWidgets(3));

    pendingHashes['/data/src/Docs/a.txt']!.complete();
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    // Docs 比完：只有这一行变成「新增」，其余还在扫描中。
    expect(find.text('新增'), findsOneWidget);
    expect(find.text('扫描中…'), findsNWidgets(2));
    expect(find.byKey(const Key('compress-row-scanning-Docs')), findsNothing);

    for (var round = 0; round < 4 && controller.loading; round++) {
      final gates = [
        for (final gate in pendingHashes.values)
          if (!gate.isCompleted) gate,
      ];
      for (final gate in gates) {
        gate.complete();
      }
      for (var i = 0; i < 3; i++) {
        await tester.pump();
      }
    }
    expect(controller.loading, isFalse);
    expect(find.text('扫描中…'), findsNothing);
    expect(find.text('新增'), findsNWidgets(3));
    expect(find.text('待压缩 3 · 待删除 0'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('没有可压缩的文件夹时给出空态', (tester) async {
    final controller = CompressTaskDetailController(
      task: _task(),
      snapshotStore: _MemoryStore(null),
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: _MemoryStore(null),
      ),
      topLevels: (_) async => const ['Docs', 'Pics'],
      scan: (_) async => const {},
      archiveStats: (_, _) async => const {},
      hasher: (_, _) async => 'h',
    );
    await controller.load();
    await pump(tester, controller);

    expect(find.text('这个任务还没有可压缩的文件夹'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('窄屏顶栏退化为图标按钮，表格不溢出', (tester) async {
    final controller = _controller(snapshot: _snapshot());
    await controller.load();
    await pump(tester, controller, size: const Size(420, 900));

    expect(find.byIcon(Icons.folder_open), findsOneWidget);
    expect(find.byIcon(Icons.folder_zip_outlined), findsOneWidget);
    expect(find.byIcon(Icons.refresh), findsOneWidget);
    // 窄屏不显示序号列，但状态与操作仍在
    expect(find.text('已变更'), findsOneWidget);
    controller.dispose();
  });
}
