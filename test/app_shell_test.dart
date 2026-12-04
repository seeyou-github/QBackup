import 'package:flutter/gestures.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/app/app.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/app/router.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';

import 'support/fakes.dart';

ProviderContainer _container(AppDatabase db) => ProviderContainer(
  overrides: [
    appDatabaseProvider.overrideWithValue(db),
    taskServiceProvider.overrideWithValue(FakeTaskService()),
    remotesProvider.overrideWith((ref) async => const <RemoteConfig>[]),
  ],
);

Widget _app(ProviderContainer container) =>
    UncontrolledProviderScope(container: container, child: const QBackupApp());

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    // appRouter 是全局单例，用例之间会残留上一次的位置；
    // 启动默认页是「压缩」，与 product 行为保持一致。
    appRouter.go('/compress');
  });

  tearDown(() => db.close());

  testWidgets('外壳默认进入压缩页并可切换到我的页', (tester) async {
    final container = _container(db);
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container));
    await tester.pumpAndSettle();

    expect(find.text('No compress tasks yet'), findsOneWidget);
    expect(find.byKey(const Key('shell-add-compress')), findsOneWidget);

    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();

    // 「我的」现在只有四个入口，主题设置挪进了「设置」页
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('WebDAV configuration'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Theme'), findsOneWidget);
  });

  testWidgets('桌面端顶栏承载标题与新建入口，二级页面不遮挡左侧栏', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = _container(db);
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container));
    await tester.pumpAndSettle();

    // 左侧栏常驻；右侧面板自带顶栏，标题在顶栏左侧、新建任务图标在右侧
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byKey(const Key('shell-top-bar')), findsOneWidget);
    // 启动页是压缩分类；同步分类的新建入口要切过去才有
    expect(find.byKey(const Key('shell-add-compress')), findsOneWidget);
    await tester.tap(find.text('Sync').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shell-add-task')), findsOneWidget);

    await tester.tap(find.byKey(const Key('shell-add-task')));
    await tester.pumpAndSettle();

    // 二级页面渲染在右侧面板内部：左侧栏仍然在，顶栏让位给页面自己的 AppBar
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byKey(const Key('shell-top-bar')), findsNothing);
    expect(find.byType(AppBar), findsOneWidget);
  });

  testWidgets('桌面端鼠标侧键「后退」可返回上一页', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = _container(db);
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sync').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shell-add-task')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shell-top-bar')), findsNothing);

    // XButton1（鼠标侧键后退）
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(NavigationRail)),
      kind: PointerDeviceKind.mouse,
      buttons: kBackMouseButton,
    );
    await gesture.up();
    await tester.pumpAndSettle();

    // 回到任务根页面：外壳顶栏重新出现
    expect(find.byKey(const Key('shell-top-bar')), findsOneWidget);
  });

  testWidgets('分类栏有「压缩」与「同步」两项，压缩页可新建压缩任务', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = _container(db);
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container));
    await tester.pumpAndSettle();

    expect(find.text('Compress'), findsWidgets);
    expect(find.text('Sync'), findsWidgets);
    // 启动即压缩分类：空态 + 顶栏的「新建压缩任务」
    expect(find.text('No compress tasks yet'), findsOneWidget);
    expect(find.byKey(const Key('shell-add-compress')), findsOneWidget);
    expect(find.byKey(const Key('shell-add-task')), findsNothing);

    // 同步根页面的顶栏仍是「新建任务」
    await tester.tap(find.text('Sync').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shell-add-task')), findsOneWidget);
    expect(find.byKey(const Key('shell-add-compress')), findsNothing);
  });

  testWidgets('同步分类不列压缩任务', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        taskServiceProvider.overrideWithValue(
          FakeTaskService([
            Task(
              id: 'c1',
              name: '压缩任务',
              direction: SyncDirection.localToRemoteCopy,
              mode: TransferMode.compress,
              checksum: ChecksumPolicy.md5,
              local: const LocalRoot.path('/data/src'),
              compress: const CompressConfig(
                outputPath: '/data/out',
                roots: [RootSelection(relPath: 'Docs')],
              ),
              remote: const LocalTarget(path: '/data/out'),
              createdAt: DateTime.utc(2026, 1, 1),
              updatedAt: DateTime.utc(2026, 1, 1),
            ),
          ]),
        ),
        remotesProvider.overrideWith((ref) async => const <RemoteConfig>[]),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container));
    await tester.pumpAndSettle();

    // 默认在压缩分类，能看到这条压缩任务
    expect(find.text('压缩任务'), findsOneWidget);

    await tester.tap(find.text('Sync').last);
    await tester.pumpAndSettle();
    expect(find.text('压缩任务'), findsNothing);
    expect(find.text('No tasks yet'), findsOneWidget);
  });
}
