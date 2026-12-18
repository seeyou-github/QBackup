import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/core/app_paths.dart';
import 'package:qbackup/core/security/local_field_codec.dart';
import 'package:qbackup/data/verify/sync_snapshot.dart';
import 'package:qbackup/data/verify/sync_snapshot_locator.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/repos/remote_repository.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/services/remote_service.dart';
import 'package:qbackup/features/diff/presentation/diff_page.dart';
import 'package:qbackup/features/progress/application/run_controller.dart';
import 'package:qbackup/features/progress/application/task_queue_controller.dart';
import 'package:qbackup/features/remote/application/remote_browser.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/fake_remote_service.dart';
import '../../support/fake_task_queue.dart';
import '../../support/localization_delegates.dart';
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

Task _task(
  String localPath, {
  SyncDirection direction = SyncDirection.localToRemoteSync,
}) => Task(
  id: 't1',
  name: '照片备份',
  direction: direction,
  mode: TransferMode.direct,
  local: LocalRoot.path(localPath),
  remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
);

/// 只记录 start 调用、不真的跑一次同步的运行控制器。
class _RecordingRunController extends RunController {
  final started = <String>[];

  @override
  RunViewState build() => const RunViewState();

  @override
  Future<void> start(Task task, {String? password}) async {
    started.add(task.id);
  }
}

/// 支持删除的假远端：删掉的条目同时从目录树里摘掉，重新扫描才看得到「已清空」。
class _RemovableService extends FakeRemoteService implements RemoteFileRemover {
  final List<String> deleted = [];

  @override
  Future<void> delete(RemoteConfig cfg, String path) async {
    deleted.add(path);
    final tree = trees[cfg.id];
    if (tree == null) return;
    for (final key in tree.keys.toList()) {
      tree[key] = (tree[key] ?? const <RemoteEntry>[])
          .where(
            (child) => child.path != path && !child.path.startsWith('$path/'),
          )
          .toList();
    }
  }
}

/// 差异列表当前一共几行（含末尾的「加载更多」）。
///
/// 直接读 ListView 的 childCount：懒建列表里屏幕外的行没有 widget 可找，
/// 只有这里能稳定看出「一页放了多少」。
int _listItemCount(WidgetTester tester) {
  final list = tester.widget<ListView>(find.byType(ListView));
  final delegate = list.childrenDelegate as SliverChildBuilderDelegate;
  return delegate.childCount!;
}

/// 懒建列表里的「加载更多」先滚动到它出现，再直接调按钮回调：点击坐标会
/// 受 AppBar 占掉的高度和视口裁剪影响，不适合在这种长列表用例里当断言手段。
void _pressLoadMore(WidgetTester tester, Finder row) {
  final button = find.descendant(of: row, matching: find.byType(TextButton));
  tester.widget<TextButton>(button).onPressed!();
}

void main() {
  late FakeRemoteService service;
  late Directory dir;
  late Directory syncDir;

  const snapshotTarget = SyncSnapshotTarget(
    kind: 'webdav',
    name: 'NAS',
    path: 'backup',
  );

  File snapshotFile() => SyncSnapshotLocator(syncDir).fileFor(snapshotTarget);

  /// 预置本地目标级快照。
  ///
  /// 目标端有文件却没有快照时，差异页会按三态判定抛 snapshot.missing——这是
  /// 刻意的（宁可报错也不把远端文件全判成多余），所以「远端已有内容」的
  /// 用例都得先摆好这份记账。
  void seedSnapshot([Map<String, SyncEntry> files = const {}]) {
    final file = snapshotFile();
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      SyncSnapshot(
        generatedAt: DateTime.utc(2026, 12, 1),
        files: files,
        target: snapshotTarget,
      ).encodeJson(),
    );
  }

  setUp(() async {
    await resetTmpConfig();
    useMemoryConfig();
    service = FakeRemoteService();
    await RemoteRepository(tmpRemotes()).save(_remote);
    dir = await Directory.systemTemp.createTemp('diff_page');
    syncDir = await AppPaths.syncSnapshots();
    if (await syncDir.exists()) {
      await syncDir.delete(recursive: true);
      await syncDir.create(recursive: true);
    }
  });

  tearDown(() async {
    await dir.delete(recursive: true);
  });

  /// `testWidgets` 体内处于 fake-async 区，真实文件 IO 必须放进 `runAsync`，
  /// 否则 Future 永远不会完成（测试表现为挂死而非失败）。
  Future<void> write(WidgetTester tester, String name, String content) async {
    await tester.runAsync(() async {
      final file = File('${dir.path}/$name');
      await file.parent.create(recursive: true);
      await file.writeAsString(content);
    });
  }

  /// 差异扫描包含真实文件 IO，假异步环境里需要 runAsync 推进。
  ///
  /// 用 `until` 谓词等目标状态，不依赖加载指示器消失的时机：扫描含真实 IO，
  /// 假异步环境里要靠 runAsync 一帧帧推进。
  Future<void> settleScan(
    WidgetTester tester, {
    bool Function()? until,
    String? reason,
  }) async {
    await tester.pump();
    var done = false;
    for (var i = 0; i < 400; i++) {
      if (until != null
          ? until()
          : find.byType(CircularProgressIndicator).evaluate().isEmpty) {
        done = true;
        break;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(done, isTrue, reason: reason ?? '差异扫描未在 4 秒内完成');
    await tester.pumpAndSettle();
  }

  Future<void> pumpPage(WidgetTester tester, Task task) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configStoreProvider.overrideWithValue(tmpConfigStore()),
          remoteServiceProvider.overrideWithValue(service),
        ],
        child: MaterialApp(
          home: DiffPage(task: task),
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await settleScan(tester);
  }

  testWidgets('rows carry the status tag', (tester) async {
    await write(tester, 'sub/a.txt', 'hello');
    seedSnapshot();
    service.seed('r1', 'backup', [
      const RemoteEntry(path: 'backup/old.txt', isDirectory: false, size: 9),
    ]);

    await pumpPage(tester, _task(dir.path));

    expect(find.text('差异：照片备份'), findsOneWidget);
    // 统计条已删：计数只按行内的标签表达。
    expect(find.text('未变 0'), findsNothing);
    expect(find.text('新增 1'), findsNothing);
    // 执行按钮在顶栏，不再贴底。
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.text('开始执行')),
      findsOneWidget,
    );
    expect(find.byTooltip('打开本地路径'), findsOneWidget);
    expect(find.byTooltip('打开远端路径'), findsOneWidget);
    expect(find.byTooltip('刷新'), findsOneWidget);

    expect(find.text('sub'), findsOneWidget);
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.text('old.txt'), findsOneWidget);
    // 删除用行尾标签表达，不再走「· 同步将删除」这行小字。
    expect(find.text('删除'), findsOneWidget);
    expect(find.textContaining('同步将删除'), findsNothing);
  });

  testWidgets('each status gets its own name color and tag', (tester) async {
    await write(tester, 'new.txt', 'a');
    await write(tester, 'mod.txt', 'changed content');
    seedSnapshot();
    service.seed('r1', 'backup', [
      const RemoteEntry(path: 'backup/mod.txt', isDirectory: false, size: 2),
      const RemoteEntry(path: 'backup/gone.txt', isDirectory: false, size: 3),
    ]);

    await pumpPage(tester, _task(dir.path));

    expect(find.text('新增'), findsOneWidget);
    expect(find.text('修改'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);

    TextStyle? styleOf(String name) =>
        tester.widget<Text>(find.text(name)).style;
    // 三种状态三种颜色：绿 / 红 / 灰。
    expect(
      {
        styleOf('new.txt')?.color,
        styleOf('mod.txt')?.color,
        styleOf('gone.txt')?.color,
      }.length,
      3,
    );
    expect(styleOf('gone.txt')?.decoration, TextDecoration.lineThrough);
    expect(styleOf('new.txt')?.decoration, isNot(TextDecoration.lineThrough));
  });

  testWidgets('变动很多时先放一页，点加载更多再放', (tester) async {
    for (var i = 0; i < 120; i++) {
      await write(tester, 'many/f$i.txt', 'x');
    }
    seedSnapshot();
    await pumpPage(tester, _task(dir.path));

    // 摊平 = 1 个目录行 + 120 个文件行；先放一页 100 行，再加一条「加载更多」。
    expect(_listItemCount(tester), 101);

    final more = find.byKey(const Key('diff-load-more'));
    await tester.scrollUntilVisible(
      more,
      400,
      scrollable: find.byType(Scrollable),
    );
    _pressLoadMore(tester, more);
    await tester.pumpAndSettle();

    // 一页放完 120 行，按钮消失。
    expect(_listItemCount(tester), 121);
    expect(find.byKey(const Key('diff-load-more')), findsNothing);
  });

  testWidgets('folders nest and can be collapsed', (tester) async {
    await write(tester, 'sub/a.txt', 'hello');
    await write(tester, 'deep/inner/b.txt', 'world');

    await pumpPage(tester, _task(dir.path));

    // 多级目录按层展开，不是把父路径整串当一个标题。
    expect(find.text('sub'), findsOneWidget);
    expect(find.text('deep'), findsOneWidget);
    expect(find.text('inner'), findsOneWidget);
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.text('b.txt'), findsOneWidget);

    await tester.tap(find.text('deep'));
    await tester.pumpAndSettle();
    expect(find.text('inner'), findsNothing);
    expect(find.text('b.txt'), findsNothing);
    // 只收起被点的那个目录，别的分支不受影响。
    expect(find.text('a.txt'), findsOneWidget);

    await tester.tap(find.text('deep'));
    await tester.pumpAndSettle();
    expect(find.text('b.txt'), findsOneWidget);
  });

  testWidgets('远端路径按钮跳到远端页并选中设备与目录', (tester) async {
    final task = _task(dir.path);
    StatefulNavigationShell? navigationShell;
    final router = GoRouter(
      initialLocation: '/tasks',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (_, _, shell) {
            navigationShell = shell;
            return shell;
          },
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/tasks',
                  builder: (_, _) => const Scaffold(body: Text('tasks-list')),
                  routes: [
                    GoRoute(
                      path: 'diff',
                      builder: (_, state) =>
                          DiffPage(task: state.extra as Task),
                    ),
                  ],
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/remote',
                  builder: (_, _) => const Scaffold(body: Text('remote-page')),
                ),
              ],
            ),
          ],
        ),
      ],
    );
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configStoreProvider.overrideWithValue(tmpConfigStore()),
          remoteServiceProvider.overrideWithValue(service),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    );
    Future<void> advance() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }

    router.push('/tasks/diff', extra: task);
    for (var i = 0; i < 6; i++) {
      await advance();
    }
    for (var i = 0; i < 200 && find.text('差异：照片备份').evaluate().isEmpty; i++) {
      await advance();
    }

    await tester.tap(find.byTooltip('打开远端路径'));
    for (var i = 0; i < 6; i++) {
      await advance();
    }

    expect(router.state.uri.path, '/remote');
    expect(find.text('remote-page'), findsOneWidget);
    // 浏览器状态已切到任务里的设备与目录，远端页一进入就显示那里。
    final browser = container.read(remoteBrowserProvider);
    expect(browser.remoteId, 'r1');
    expect(browser.path, 'backup');
    // 没有弹框残留，详情页也从任务分支栈里关掉了。
    expect(find.text('远端路径'), findsNothing);
    navigationShell!.goBranch(0);
    for (var i = 0; i < 6; i++) {
      await advance();
    }
    expect(find.text('tasks-list'), findsOneWidget);
    expect(find.text('差异：照片备份'), findsNothing);
  });

  testWidgets('没有「仅显示差异」开关：未变的文件始终不列', (tester) async {
    await write(tester, 'keep.txt', 'same');
    // 快照里的 mtime 与本地一致 → 走 3.1 直接判定「未变」，连摘要都不算。
    // stat 是真实 IO：fake-async 里必须走 runAsync，否则 Future 永不完成，
    // 整个用例会挂到 testWidgets 的 10 分钟超时。
    final stat = await tester.runAsync(
      () => File('${dir.path}/keep.txt').stat(),
    );
    seedSnapshot({
      'keep.txt': SyncEntry(
        size: 4,
        mtime: stat!.modified.toUtc().toIso8601String(),
        md5: 'ignored',
      ),
    });
    service.seed('r1', 'backup', [
      const RemoteEntry(path: 'backup/keep.txt', isDirectory: false, size: 4),
    ]);

    await pumpPage(tester, _task(dir.path));

    // 开关已经撤掉，默认（也是唯一）行为就是只看差异。
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.text('仅显示差异'), findsNothing);
    expect(find.text('keep.txt'), findsNothing);
    // 全都一样时直接给「已是最新」。
    expect(find.text('已是最新'), findsOneWidget);
  });

  testWidgets('本地与快照一致：不拉远端列表也直接显示「已是最新」', (tester) async {
    await write(tester, 'a.txt', 'abcd');
    final stat = await tester.runAsync(() => File('${dir.path}/a.txt').stat());
    seedSnapshot({
      'a.txt': SyncEntry(
        size: 4,
        mtime: stat!.modified.toUtc().toIso8601String(),
        md5: 'ignored',
      ),
    });
    service.listCalls.clear();

    await pumpPage(tester, _task(dir.path));

    expect(find.text('已是最新'), findsOneWidget);
    // 关键：本地没变，连远端列表都不拉。
    expect(service.listCalls, isEmpty);
  });

  testWidgets('局域网目标不走快路径：接收端文件被删后仍能检出差异', (tester) async {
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
    await tester.runAsync(() => RemoteRepository(tmpRemotes()).save(lanRemote));
    await write(tester, 'a.txt', 'abcd');
    final stat = await tester.runAsync(() => File('${dir.path}/a.txt').stat());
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
        generatedAt: DateTime.utc(2026, 12, 1),
        files: {
          'a.txt': SyncEntry(
            size: 4,
            mtime: stat!.modified.toUtc().toIso8601String(),
            md5: md5.convert(utf8.encode('abcd')).toString(),
          ),
        },
        target: lanTarget,
      ).encodeJson(),
    );
    service.listCalls.clear();

    await pumpPage(
      tester,
      _task(dir.path).copyWith(
        remote: const LanTarget(deviceId: 'lan1', path: 'backup'),
      ),
    );

    expect(find.text('已是最新'), findsNothing);
    expect(service.listCalls, isNotEmpty);
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.text('新增'), findsOneWidget);
  });

  testWidgets('内容相同、只有 mtime 变 → 标「仅时间戳」，不算作修改', (tester) async {
    await write(tester, 'a.txt', 'abcd');
    // 快照记着同一份内容（摘要与磁盘一致），但 mtime 是很久以前
    seedSnapshot({
      'a.txt': SyncEntry(
        size: 4,
        mtime: DateTime.utc(2026, 1, 1).toIso8601String(),
        md5: md5.convert(utf8.encode('abcd')).toString(),
      ),
    });
    service.seed('r1', 'backup', [
      const RemoteEntry(path: 'backup/a.txt', isDirectory: false, size: 4),
    ]);

    await pumpPage(tester, _task(dir.path));

    expect(find.text('仅时间戳'), findsOneWidget);
    expect(find.text('修改'), findsNothing);
    expect(find.text('a.txt'), findsOneWidget);
  });

  testWidgets('copy mode keeps remote extras', (tester) async {
    await write(tester, 'a.txt', 'x');
    seedSnapshot();
    service.seed('r1', 'backup', [
      const RemoteEntry(path: 'backup/extra.txt', isDirectory: false, size: 2),
    ]);

    await pumpPage(
      tester,
      _task(dir.path, direction: SyncDirection.localToRemoteCopy),
    );

    expect(find.textContaining('复制模式保留'), findsNothing);
    expect(find.text('保留'), findsOneWidget);
    expect(find.text('extra.txt'), findsOneWidget);
  });

  testWidgets('shows up-to-date state when nothing differs', (tester) async {
    await pumpPage(tester, _task(dir.path));

    expect(find.text('已是最新'), findsOneWidget);
    expect(find.text('本地与远端没有差异。'), findsOneWidget);
    expect(find.text('开始执行'), findsNothing);
  });

  testWidgets('surfaces scan errors and retries', (tester) async {
    service.listError = const AppError(
      AppErrorCategory.auth,
      code: 'auth.invalid',
    );

    await pumpPage(tester, _task(dir.path));

    expect(find.text('加载失败'), findsOneWidget);
    expect(find.text('auth.invalid'), findsOneWidget);

    service.listError = null;
    await tester.tap(find.text('重试'));
    await settleScan(
      tester,
      until: () => find.text('已是最新').evaluate().isNotEmpty,
    );
    expect(find.text('已是最新'), findsOneWidget);
  });

  testWidgets('快照缺失给出可操作的出路：确认后清空目标端并重新扫描', (tester) async {
    final removable = _RemovableService();
    service = removable;
    await write(tester, 'a.txt', 'abc');
    // 远端有文件却没有快照：三态判定抛 snapshot.missing。
    removable.seed('r1', 'backup', [
      const RemoteEntry(
        path: 'backup/stranger.txt',
        isDirectory: false,
        size: 4,
      ),
    ]);

    await pumpPage(tester, _task(dir.path));

    // 专用出路：说明「快照是什么」+ 一个能继续的动作，而不是只有一句「重试」。
    expect(find.text('加载失败'), findsOneWidget);
    expect(find.textContaining('内容快照'), findsOneWidget);
    expect(find.text('清空目标端并重新开始'), findsOneWidget);
    expect(find.text('重试'), findsNothing);

    await tester.tap(find.text('清空目标端并重新开始'));
    await tester.pumpAndSettle();
    // 破坏性动作必须先确认，「取消」就是什么都不做。
    expect(find.textContaining('此操作不可撤销'), findsOneWidget);

    await tester.tap(find.byKey(const Key('snapshot-missing-confirm')));
    await settleScan(
      tester,
      until: () => find.text('新增').evaluate().isNotEmpty,
      reason: '清空目标端后没有回到冷启动',
    );

    // `.qbackup/` 之外的内容被删掉，本地文件变成「新增」，可以正常执行。
    expect(removable.deleted, ['backup/stranger.txt']);
    expect(find.text('a.txt'), findsOneWidget);
  });

  testWidgets('快照缺失可创建本地同步快照：确认后写入快照并重新扫描', (tester) async {
    await write(tester, 'a.txt', 'abc');
    service.seed('r1', 'backup', [
      const RemoteEntry(path: 'backup/a.txt', isDirectory: false, size: 3),
    ]);
    await pumpPage(tester, _task(dir.path));

    expect(find.text('创建本地同步快照'), findsOneWidget);
    expect(snapshotFile().existsSync(), isFalse);

    await tester.tap(find.text('创建本地同步快照'));
    await tester.pumpAndSettle();
    expect(find.text('需要确保远端和本地文件一致。'), findsOneWidget);

    await tester.tap(find.byKey(const Key('snapshot-create-local-confirm')));
    // 确认后的快照写入与重新扫描都含真实文件 IO，用带时长的 pump 推进。
    for (
      var i = 0;
      i < 200 &&
          !(snapshotFile().existsSync() &&
              find.text('创建本地同步快照').evaluate().isEmpty);
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(snapshotFile().existsSync(), isTrue, reason: '确认后没有创建本地同步快照');
    expect(snapshotFile().readAsStringSync(), contains('a.txt'));
    expect(find.text('创建本地同步快照'), findsNothing);
  });

  testWidgets('refresh action recomputes the diff', (tester) async {
    await pumpPage(tester, _task(dir.path));
    expect(find.text('已是最新'), findsOneWidget);

    await write(tester, 'new.txt', 'content');
    await tester.tap(find.byTooltip('刷新'));
    await tester.pump();
    // 刷新期间不能沿用旧的「已是最新」画面，必须给出扫描动画。
    expect(find.text('正在扫描差异…'), findsOneWidget);
    // 顶栏刷新按钮也转圈，加上主体扫描动画至少两个进度圈。
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    await settleScan(
      tester,
      until: () => find.text('new.txt').evaluate().isNotEmpty,
      reason: '刷新后没有重新扫描出新增文件',
    );

    expect(find.text('new.txt'), findsOneWidget);
    expect(find.text('已是最新'), findsNothing);
  });

  /// 点执行后跳到进度页时，压在「任务」分支上的详情页必须一起关掉，
  /// 否则用户切回「任务」tab 又会回到这张差异页。
  testWidgets('点执行后跳进度页，并关掉压在任务分支上的详情页', (tester) async {
    await write(tester, 'new.txt', 'content');
    service.seed('r1', 'backup', const []);
    final task = _task(dir.path);
    final run = _RecordingRunController();

    // 复刻 app 的分壳结构：tasks 分支里 tasks → diff 两级，progress 是另一个
    // 分支。这样 pop 只作用于 tasks 分支栈，go('/progress') 切换分支——
    // 正是「详情页没被关掉」这个 bug 能复现的前提。
    // 用 shell builder 拿到导航壳引用，测试末尾据此切回任务分支。
    StatefulNavigationShell? navigationShell;
    final router = GoRouter(
      initialLocation: '/tasks',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, navShell) {
            navigationShell = navShell;
            return navShell;
          },
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/tasks',
                  builder: (_, _) => const Scaffold(body: Text('tasks-list')),
                  routes: [
                    GoRoute(
                      path: 'diff',
                      builder: (_, state) =>
                          DiffPage(task: state.extra as Task),
                    ),
                  ],
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/progress',
                  builder: (_, _) =>
                      const Scaffold(body: Text('progress-page')),
                ),
              ],
            ),
          ],
        ),
      ],
    );

    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configStoreProvider.overrideWithValue(tmpConfigStore()),
          remoteServiceProvider.overrideWithValue(service),
          runControllerProvider.overrideWith(() => run),
          // 「开始执行」= 入队；队列替身把入队直接转给被替身的运行控制器。
          taskQueueProvider.overrideWith(
            () => FakeTaskQueueController(
              onEnqueue: (task) async {
                await run.start(task);
                return null;
              },
            ),
          ),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    // 路由转场动画在 fake-async 下不会自行收敛，统一用定时 pump 推进，
    // 不用 pumpAndSettle（会超时）。
    Future<void> advance() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }

    for (var i = 0; i < 6; i++) {
      await advance();
    }

    // 模拟从任务卡片 push 进详情页。
    router.push('/tasks/diff', extra: task);
    for (var i = 0; i < 6; i++) {
      await advance();
    }
    // 差异扫描含真实文件 IO：轮询到「开始执行」出现为止。
    for (var i = 0; i < 200 && find.text('开始执行').evaluate().isEmpty; i++) {
      await advance();
    }
    expect(find.text('差异：照片备份'), findsOneWidget);

    await tester.tap(
      find.descendant(of: find.byType(AppBar), matching: find.text('开始执行')),
    );
    for (var i = 0; i < 6; i++) {
      await advance();
    }

    expect(run.started, [task.id]);
    expect(router.state.uri.path, '/progress');

    // 切回任务分支：应该看到列表页，而不是又回到差异页。
    navigationShell!.goBranch(0);
    for (var i = 0; i < 6; i++) {
      await advance();
    }
    expect(find.text('tasks-list'), findsOneWidget);
    expect(find.text('差异：照片备份'), findsNothing);
  });
}
