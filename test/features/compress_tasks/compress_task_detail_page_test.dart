import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/core/widgets/file_tree.dart';
import 'package:qbackup/data/archive/archive_engine.dart';
import 'package:qbackup/data/local/compress_snapshot_database.dart';
import 'package:qbackup/data/local/compress_task_snapshot_store.dart';
import 'package:qbackup/data/services/local_compress_run_service.dart';
import 'package:qbackup/domain/models/archive.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/compress_task_snapshot.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/planning/compress_task_planner.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';
import 'package:qbackup/domain/run/cancellation.dart';
import 'package:qbackup/features/compress_tasks/application/compress_task_detail_controller.dart';
import 'package:qbackup/features/compress_tasks/presentation/compress_task_detail_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/localization_delegates.dart';

/// 内存快照：widget 测试的 fake async 里不适合做真实库读写。
class _MemoryStore extends CompressTaskSnapshotStore {
  _MemoryStore(this.snapshot) : super(CompressSnapshotDatabase.inMemory());

  CompressTaskSnapshot? snapshot;

  @override
  Future<CompressTaskSnapshot?> load(String taskId) async => snapshot;

  @override
  Future<void> save(
    String taskId,
    CompressTaskSnapshot value, {
    String? root,
    DateTime? updatedAt,
  }) async {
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

/// 假扫描器：[_entries] 是整棵树的快照，按一级子目录切片，模拟「只扫某个根」。
///
/// 控制器传进来的是拼好的绝对路径（`/data/src/Docs`），而 [_entries] 的键是
/// 相对源目录的（`Docs/a.txt`）：先取最后一段当初级名，否则前缀永远对不上，
/// 每个根都会扫出空表、整张表一行都不剩。
Map<String, FsEntry> _under(String dir) {
  final prefix = '${_rootName(dir)}/';
  return {
    for (final entry in _entries().entries)
      if (entry.key.startsWith(prefix))
        entry.key.substring(prefix.length): entry.value,
  };
}

/// 假扫描器拿到的绝对路径（`/data/src/Docs`）→ 一级子目录名（`Docs`）。
String _rootName(String dir) => dir.replaceAll('\\', '/').split('/').last;

/// 一级子项：默认全是目录；[files] 里的当根目录散文件（不压缩、直接复制）。
List<FsEntry> _items(List<String> dirs, {List<String> files = const []}) => [
  for (final dir in dirs) FsEntry(path: dir, isDirectory: true),
  for (final file in files)
    FsEntry(
      path: file,
      isDirectory: false,
      size: 3,
      modified: DateTime.utc(2026, 1, 1),
    ),
];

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
  LocalCompressRunService? runService,
}) => CompressTaskDetailController(
  task: task ?? _task(),
  snapshotStore: _MemoryStore(snapshot),
  runService:
      runService ??
      LocalCompressRunService(
        // 页面测试默认不触发执行，引擎不会被真正用上。
        engine: DartArchiveEngine(useIsolate: false),
        store: _MemoryStore(null),
      ),
  globalExcludes: const ExcludeRuleSet(),
  // 列一级子项必须注入：默认实现走真实 dart:io，而 testWidgets 的 FakeAsync
  // 里真实 IO 不会完成，测试会一直等到 10 分钟超时。
  topLevels: (_) async => _items(const ['Docs', 'Pics', 'New', 'Gone']),
  scan: (root) async => _rootName(root) == 'Gone'
      // 真实扫描器对不存在的目录抛 local.notFound：磁盘上「目录没了」与
      // 「目录还在但一个文件都没有」不能混为一谈，假扫描器也得照这个来。
      ? throw const AppError(
          AppErrorCategory.config,
          code: 'local.notFound',
          message: 'Gone',
        )
      : _under(root),
  archiveStats: (_, _) async => archives,
  hasher: (_, _) async => 'hash',
);

/// 执行必失败的 run service：模拟源文件被别的程序独占（Windows 共享冲突）。
///
/// 页面测试不碰真实 IO（FakeAsync 里会挂住），所以直接给出「一行失败」的结果，
/// 只验证弹框能不能把文件夹、具体文件与原因说清楚。
class _FailingRunService extends LocalCompressRunService {
  _FailingRunService()
    : super(
        engine: DartArchiveEngine(useIsolate: false),
        store: _MemoryStore(null),
      );

  @override
  Future<CompressTaskRunResult> run({
    required Task task,
    required CompressTaskPlan plan,
    required Map<String, FsEntry> entries,
    required CompressTaskSnapshot snapshot,
    String? password,
    CancellationToken? cancel,
    void Function(int index, String rootRelPath)? onItemStart,
    void Function(int index, CompressItemResult result)? onItem,
    void Function(int index, ArchiveProgress progress, String name)?
    onArchiveProgress,
  }) async {
    const failure = CompressItemResult(
      rootRelPath: 'Docs',
      action: CompressRowAction.compress,
      ok: false,
      errorCode: 'archive.io',
      errorPath: r'D:\src\Docs\busy.sqlite',
      errorMessage: '另一个程序正在使用此文件，进程无法访问。',
    );
    // 和真执行器一样逐行回调：表格里的「失败」标记靠它落下来。
    onItemStart?.call(0, failure.rootRelPath);
    onItem?.call(0, failure);
    return const CompressTaskRunResult(items: [failure]);
  }
}

/// 造一个「Docs 下 [count] 个文件全部改动过」的控制器（大目录用）。
///
/// 变动文件全部落在同一个目录里，摊平后就是「1 个目录行 + count 个文件行」。
CompressTaskDetailController _bigController(int count) {
  final when = DateTime.utc(2026, 1, 1);
  return CompressTaskDetailController(
    task: _task(),
    snapshotStore: _MemoryStore(
      CompressTaskSnapshot(
        checksumPolicy: 'md5',
        files: {
          for (var i = 0; i < count; i++)
            'Docs/f$i.txt': SnapshotFile(
              size: 1,
              modified: when,
              checksum: 'old',
            ),
        },
        archives: {
          'Docs.zip': SnapshotArchive(
            name: 'Docs.zip',
            rootRelPath: 'Docs',
            size: 1,
            checksum: 'old',
            modified: when,
          ),
        },
      ),
    ),
    runService: LocalCompressRunService(
      engine: DartArchiveEngine(useIsolate: false),
      store: _MemoryStore(null),
    ),
    globalExcludes: const ExcludeRuleSet(),
    topLevels: (_) async => _items(const ['Docs']),
    scan: (_) async => {
      for (var i = 0; i < count; i++)
        'f$i.txt': FsEntry(
          path: 'f$i.txt',
          isDirectory: false,
          size: 5,
          modified: when,
        ),
    },
    archiveStats: (_, _) async => {
      'Docs.zip': ArchiveStat(size: 1, modified: when),
    },
    hasher: (_, _) async => 'new-hash',
  );
}

/// 「加载更多」在懒建列表里可能还没进缓存区，且点击坐标容易落到视口外，
/// 所以先滚动到它出现，再直接调按钮回调验证分页状态。
void _pressLoadMore(WidgetTester tester, Finder row) {
  final button = find.descendant(of: row, matching: find.byType(TextButton));
  tester.widget<TextButton>(button).onPressed!();
}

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
      // 页面是 ConsumerStatefulWidget：即便注入了控制器，它挂载时也要找
      // ProviderScope，缺了会在 didChangeDependencies 里抛 No ProviderScope。
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CompressTaskDetailPage(task: _task(), controller: controller),
        ),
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
    // 虽然没有文件变动，但「包被删」有说明可看，仍然可以展开。
    await tester.tap(find.byKey(const Key('compress-row-toggle-Pics')));
    await tester.pumpAndSettle();
    expect(find.text('没有需要处理的变动'), findsOneWidget);
    expect(find.text('压缩包不在保存文件夹里'), findsOneWidget);
    await tester.tap(find.byKey(const Key('compress-row-toggle-Pics')));
    await tester.pumpAndSettle();
    expect(find.text('压缩包不在保存文件夹里'), findsNothing);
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
    // 顶栏的次要入口始终只显示图标，靠 tooltip 说明；宽屏也不占文字宽度。
    final openSource = tester.widget<IconButton>(
      find.byKey(const Key('compress-detail-open-source')),
    );
    expect(openSource.tooltip, '打开源文件夹');
    expect((openSource.icon as Icon).icon, Icons.folder_open_outlined);
    final openArchive = tester.widget<IconButton>(
      find.byKey(const Key('compress-detail-open-archive')),
    );
    expect(openArchive.tooltip, '打开压缩文件夹');
    expect((openArchive.icon as Icon).icon, Icons.archive_outlined);
    final redetect = tester.widget<IconButton>(
      find.byKey(const Key('compress-detail-redetect')),
    );
    expect(redetect.tooltip, '重新检测');
    expect(find.text('打开源文件夹'), findsNothing);
    expect(find.text('打开压缩文件夹'), findsNothing);
    expect(find.text('重新检测'), findsNothing);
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
    // 变动文件按目录收成树：目录行 + 文件行，文件只显示末段名字。
    expect(find.byKey(const Key('compress-change-Docs')), findsOneWidget);
    expect(find.byKey(const Key('compress-change-Docs/a.txt')), findsOneWidget);
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.text('Docs/a.txt'), findsNothing);
    // 与差异页同款的「修改」标签。
    expect(find.text('修改'), findsOneWidget);

    // 点目录收起这一支。
    await tester.tap(find.byKey(const Key('compress-change-Docs')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('compress-change-Docs/a.txt')), findsNothing);
    expect(find.byKey(const Key('compress-change-Docs')), findsOneWidget);

    await tester.tap(find.byKey(const Key('compress-row-toggle-Docs')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('compress-change-Docs')), findsNothing);
    controller.dispose();
  });

  testWidgets('展开上千个变动文件只建可见的那几行', (tester) async {
    // 真实场景：一个 AppData 目录 3740 个变动文件。展开时如果把整棵树塞进
    // 一行里建出来，界面会直接卡死；而且「一个条目高得离谱」会让滚动条只能
    // 按估算高度定位，一拖就跳到底。
    const count = 1200;
    final controller = _bigController(count);
    await controller.load();
    expect(controller.rowOf('Docs')!.changes.length, count);

    await pump(tester, controller);
    await tester.tap(find.byKey(const Key('compress-row-toggle-Docs')));
    await tester.pumpAndSettle();

    // 展开后一级行本身还是原来那么高：展开区是它后面的独立条目，不是一个
    // 巨大的 item，滚动条才能按真实高度定位。
    expect(
      tester.getSize(find.byKey(const Key('compress-row-Docs'))).height,
      lessThan(80),
    );
    // 只有可见（含少量缓存区）的行被建出来，不是 1200 个。
    expect(find.byType(FileTreeRow).evaluate().length, lessThan(80));
    controller.dispose();
  });

  testWidgets('变动文件树分页：先放一页，点加载更多再放一页', (tester) async {
    const count = 250;
    final controller = _bigController(count);
    await controller.load();
    await pump(tester, controller);
    await tester.tap(find.byKey(const Key('compress-row-toggle-Docs')));
    await tester.pumpAndSettle();

    // 摊平后是「1 个目录行 + 250 个文件行」，一页 100 行，还剩 151 行。
    final more = find.byKey(const Key('compress-change-more-Docs'));
    await tester.scrollUntilVisible(
      more,
      400,
      scrollable: find.byType(Scrollable),
    );
    expect(find.text('加载更多（还有 151 项）'), findsOneWidget);

    _pressLoadMore(tester, more);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      more,
      400,
      scrollable: find.byType(Scrollable),
    );
    expect(find.text('加载更多（还有 51 项）'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('变动文件树的增删改标志与差异页一致', (tester) async {
    final when = DateTime.utc(2026, 1, 1);
    final snapshot = CompressTaskSnapshot(
      checksumPolicy: 'md5',
      files: {
        'Docs/mod.txt': SnapshotFile(size: 1, modified: when, checksum: 'old'),
        'Docs/del.txt': SnapshotFile(size: 3, modified: when, checksum: 'old'),
      },
      archives: {
        'Docs.zip': SnapshotArchive(
          name: 'Docs.zip',
          rootRelPath: 'Docs',
          size: 1,
          checksum: 'old',
        ),
      },
    );
    FsEntry file(String path, int size) =>
        FsEntry(path: path, isDirectory: false, size: size, modified: when);
    final controller = CompressTaskDetailController(
      task: _task(),
      snapshotStore: _MemoryStore(snapshot),
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: _MemoryStore(null),
      ),
      globalExcludes: const ExcludeRuleSet(),
      topLevels: (_) async => _items(const ['Docs']),
      scan: (path) async => {
        'mod.txt': file('mod.txt', 2),
        'new.txt': file('new.txt', 3),
      },
      archiveStats: (_, _) async => {'Docs.zip': const ArchiveStat(size: 1)},
      hasher: (_, _) async => 'hash',
    );
    await controller.load();
    expect(
      controller.rowOf('Docs')!.changes.map((change) => change.status).toSet(),
      {
        CompressFileChangeStatus.modified,
        CompressFileChangeStatus.added,
        CompressFileChangeStatus.deleted,
      },
    );

    await pump(tester, controller);
    await tester.tap(find.byKey(const Key('compress-row-toggle-Docs')));
    await tester.pumpAndSettle();

    expect(find.text('新增'), findsOneWidget);
    expect(find.text('修改'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    for (final path in ['Docs/mod.txt', 'Docs/new.txt', 'Docs/del.txt']) {
      expect(find.byKey(Key('compress-change-$path')), findsOneWidget);
    }
    controller.dispose();
  });

  testWidgets('无变化的一级子文件夹不可展开，不显示空面板', (tester) async {
    final when = DateTime.utc(2026, 1, 1);
    final snapshot = CompressTaskSnapshot(
      checksumPolicy: ChecksumPolicy.size.name,
      files: {'Docs/a.txt': SnapshotFile(size: 5, modified: when)},
      archives: {
        'Docs.zip': SnapshotArchive(
          name: 'Docs.zip',
          rootRelPath: 'Docs',
          size: 1,
          checksum: '',
          modified: when,
        ),
      },
    );
    final controller = CompressTaskDetailController(
      task: _task().copyWith(checksum: ChecksumPolicy.size),
      snapshotStore: _MemoryStore(snapshot),
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: _MemoryStore(null),
      ),
      globalExcludes: const ExcludeRuleSet(),
      topLevels: (_) async => _items(const ['Docs']),
      scan: (path) async => {
        'a.txt': FsEntry(
          path: 'a.txt',
          isDirectory: false,
          size: 5,
          modified: when,
        ),
      },
      archiveStats: (_, _) async => {
        'Docs.zip': ArchiveStat(size: 1, modified: when),
      },
      hasher: (_, _) async => '',
    );
    await controller.load();
    expect(controller.rowOf('Docs')!.status, CompressRowStatus.unchanged);

    await pump(tester, controller);
    // 没有箭头 = 没有「可展开」的暗示。
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    await tester.tap(find.byKey(const Key('compress-row-toggle-Docs')));
    await tester.pumpAndSettle();
    expect(find.text('没有需要处理的变动'), findsNothing);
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
      topLevels: (_) async => _items(const ['Docs', 'Pics', 'New']),
      scan: (root) async {
        await scanGate.future;
        return _under(root);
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
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CompressTaskDetailPage(task: _task(), controller: controller),
        ),
      ),
    );
    await tester.pump();
    unawaited(controller.load());
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }

    // 底部悬浮进度一开始就在，报的是逐根比对进度（不再有「扫描源目录」阶段）。
    final label = find.byKey(const Key('compress-detail-progress-label'));
    expect(label, findsOneWidget);
    expect(find.text('正在与快照对比 0/3'), findsOneWidget);
    expect(tester.getBottomLeft(label).dy, greaterThan(800));

    scanGate.complete();
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    expect(find.text('正在与快照对比 0/3'), findsOneWidget);
    // 一行都还没比完。只有排第一的 Docs 真在扫，后两行排队 → 「待扫描」。
    expect(find.text('扫描中…'), findsOneWidget);
    expect(find.text('待扫描'), findsNWidgets(2));
    expect(find.byKey(const Key('compress-row-scanning-Docs')), findsOneWidget);
    expect(find.byKey(const Key('compress-row-pending-New')), findsOneWidget);
    expect(find.byKey(const Key('compress-row-pending-Pics')), findsOneWidget);

    // 第一个文件夹比完：这一行就地换成真实状态，计数同步前进。
    pendingHashes['/data/src/Docs/a.txt']!.complete();
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }
    expect(find.textContaining('正在与快照对比 1/3'), findsOneWidget);
    expect(find.byKey(const Key('compress-row-Docs')), findsOneWidget);
    expect(find.byKey(const Key('compress-row-scanning-Docs')), findsNothing);
    // 轮到第二个根 New 在扫，Pics 仍排队。
    expect(find.byKey(const Key('compress-row-scanning-New')), findsOneWidget);
    expect(find.byKey(const Key('compress-row-pending-Pics')), findsOneWidget);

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
    final controller = CompressTaskDetailController(
      task: _task(),
      snapshotStore: _MemoryStore(null),
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: _MemoryStore(null),
      ),
      topLevels: (_) async => _items(const ['Docs', 'Pics', 'New']),
      scan: (root) async {
        await scanGate.future;
        return _under(root);
      },
      archiveStats: (_, _) async => const {},
      // 首轮没有快照，摘要不该被读；给个立刻返回的实现兜底，避免走 isolate。
      hasher: (_, _) async => 'h',
    );

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CompressTaskDetailPage(task: _task(), controller: controller),
        ),
      ),
    );
    await tester.pump();
    unawaited(controller.load());
    for (var i = 0; i < 3; i++) {
      await tester.pump();
    }

    // 目录还没扫完，但一级子文件夹已经成行：只有第一根写「扫描中…」，
    // 后面排队的写「待扫描」——不能整列都显示扫描中。
    for (final root in ['Docs', 'New', 'Pics']) {
      expect(find.byKey(Key('compress-row-$root')), findsOneWidget);
    }
    expect(find.byKey(const Key('compress-row-scanning-Docs')), findsOneWidget);
    expect(find.byKey(const Key('compress-row-pending-New')), findsOneWidget);
    expect(find.byKey(const Key('compress-row-pending-Pics')), findsOneWidget);
    expect(find.text('扫描中…'), findsOneWidget);
    expect(find.text('待扫描'), findsNWidgets(2));
    expect(find.text('新增'), findsNothing);
    // 摘要条一进页面就固定显示：第一行还没比完，数字先按 0 摆着，扫完再更新。
    expect(find.text('待压缩 0 · 待删除 0'), findsOneWidget);

    scanGate.complete();
    for (var i = 0; i < 40 && controller.loading; i++) {
      await tester.pump();
    }
    // 首轮没有快照：每个文件都算新增，不必读摘要，三行会一起从占位变真实状态。
    // （「逐根跳、一根一根换状态」由上一个用例用非空快照覆盖。）
    expect(controller.loading, isFalse);
    expect(find.text('扫描中…'), findsNothing);
    expect(find.text('待扫描'), findsNothing);
    expect(find.text('新增'), findsNWidgets(3));
    expect(find.text('待压缩 3 · 待删除 0'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('一级子文件夹套排除规则：被排除的根不出现、也不显示扫描中', (tester) async {
    final when = DateTime.utc(2026, 1, 1);
    final controller = CompressTaskDetailController(
      task: _task(),
      snapshotStore: _MemoryStore(null),
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: _MemoryStore(null),
      ),
      // 全局规则把 ADB 整块排除。
      globalExcludes: const ExcludeRuleSet(dirs: ['ADB']),
      topLevels: (_) async => _items(const ['ADB', 'Docs', 'New', 'Pics']),
      scan: (root) async => _rootName(root) == 'ADB'
          ? {
              'adb.txt': FsEntry(
                path: 'adb.txt',
                isDirectory: false,
                size: 1,
                modified: when,
              ),
            }
          : _under(root),
      archiveStats: (_, _) async => const {},
      hasher: (_, _) async => 'h',
    );
    await controller.load();
    await pump(tester, controller);

    // 被排除的根连「扫描中…」都不该出现：用户会以为它要产出压缩包。
    expect(controller.order, ['Docs', 'New', 'Pics']);
    expect(find.byKey(const Key('compress-row-ADB')), findsNothing);
    expect(find.text('扫描中…'), findsNothing);
    expect(find.byKey(const Key('compress-row-Docs')), findsOneWidget);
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
      // 源目录下一个一级子文件夹都没有（空文件夹算可压缩的，不算空态）。
      topLevels: (_) async => const [],
      scan: (_) async => const {},
      archiveStats: (_, _) async => const {},
      hasher: (_, _) async => 'h',
    );
    await controller.load();
    await pump(tester, controller);

    expect(find.text('这个任务还没有可压缩的文件夹'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('空文件夹也正常出状态：新增 + 压缩，不再停在「待扫描」', (tester) async {
    final controller = CompressTaskDetailController(
      task: _task(),
      snapshotStore: _MemoryStore(null),
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: _MemoryStore(null),
      ),
      topLevels: (_) async => _items(const ['Docs', 'Empty']),
      // Empty 目录存在但一个文件都扫不出来。
      scan: (root) async =>
          _rootName(root) == 'Empty' ? const {} : _under(root),
      archiveStats: (_, _) async => const {},
      hasher: (_, _) async => 'h',
    );
    await controller.load();
    await pump(tester, controller);

    // 空文件夹不再留在占位行上：有真实状态、有可点的「压缩」。
    expect(find.byKey(const Key('compress-row-Empty')), findsOneWidget);
    expect(find.byKey(const Key('compress-row-pending-Empty')), findsNothing);
    expect(find.byKey(const Key('compress-row-action-Empty')), findsOneWidget);
    expect(controller.rowOf('Empty')!.status, CompressRowStatus.added);
    expect(find.text('新增'), findsNWidgets(2));
    expect(find.text('待压缩 2 · 待删除 0'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('根目录散文件成行：动作是复制、不给展开箭头', (tester) async {
    final controller = CompressTaskDetailController(
      task: _task(),
      snapshotStore: _MemoryStore(null),
      runService: LocalCompressRunService(
        engine: DartArchiveEngine(useIsolate: false),
        store: _MemoryStore(null),
      ),
      globalExcludes: const ExcludeRuleSet(),
      topLevels: (_) async => _items(const ['Docs'], files: const ['note.txt']),
      scan: (root) async => _under(root),
      archiveStats: (_, _) async => const {},
      hasher: (_, _) async => 'h',
    );
    await controller.load();
    await pump(tester, controller);

    // 散文件不压缩：动作是「复制」，输出列还没有副本（显示「无」）。
    expect(find.text('note.txt'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
    expect(find.byIcon(Icons.insert_drive_file_outlined), findsOneWidget);
    // 摘要把「待同步」单独报出来，别混进「待压缩」。
    expect(find.text('待压缩 1 · 待删除 0 · 待同步 1'), findsOneWidget);

    // 整行就是一个文件，点了也不展开空面板。
    await tester.tap(find.byKey(const Key('compress-row-toggle-note.txt')));
    await tester.pumpAndSettle();
    expect(find.text('没有需要处理的变动'), findsNothing);
    controller.dispose();
  });

  testWidgets('执行失败时弹框说清哪个文件、什么原因', (tester) async {
    final controller = _controller(
      snapshot: _snapshot(),
      runService: _FailingRunService(),
    );
    await controller.load();
    await pump(tester, controller);

    await tester.tap(find.byKey(const Key('compress-detail-run')));
    await tester.pumpAndSettle();

    // 只说「1 项处理失败」用户没法行动：必须给出文件夹、具体文件与 OS 原因。
    expect(find.textContaining('1 项处理失败'), findsOneWidget);
    expect(find.textContaining('Docs'), findsWidgets);
    expect(find.textContaining(r'D:\src\Docs\busy.sqlite'), findsOneWidget);
    expect(find.textContaining('另一个程序正在使用此文件'), findsOneWidget);
    // 点掉：同一时刻只留一个提示框，不关掉会挡住后面用例的弹框。
    await tester.tap(find.byKey(const Key('app-alert-ok')));
    await tester.pumpAndSettle();

    // 失败的那一行在表里明确标出来，而不是只靠一个关掉就消失的弹框。
    expect(find.byKey(const Key('compress-row-failed-Docs')), findsOneWidget);

    // 重新检测后上一轮的失败标记不再挂着。
    await tester.tap(find.byKey(const Key('compress-detail-redetect')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('compress-row-failed-Docs')), findsNothing);
    controller.dispose();
  });

  testWidgets('窄屏顶栏退化为图标按钮，表格不溢出', (tester) async {
    final controller = _controller(snapshot: _snapshot());
    await controller.load();
    await pump(tester, controller, size: const Size(420, 900));

    expect(find.byIcon(Icons.folder_open_outlined), findsOneWidget);
    expect(find.byIcon(Icons.archive_outlined), findsOneWidget);
    expect(find.byIcon(Icons.refresh), findsOneWidget);
    // 窄屏不显示序号列，但状态与操作仍在
    expect(find.text('已变更'), findsOneWidget);
    controller.dispose();
  });
}
