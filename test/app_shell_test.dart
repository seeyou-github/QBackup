import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/app/app.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/app/router.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/features/profile/application/hide_compress_controller.dart';

import 'support/fakes.dart';

ProviderContainer _container() => ProviderContainer(
  overrides: [
    taskServiceProvider.overrideWithValue(FakeTaskService()),
    remotesProvider.overrideWith((ref) async => const <RemoteConfig>[]),
  ],
);

Widget _app(ProviderContainer container) =>
    UncontrolledProviderScope(container: container, child: const QBackupApp());

void main() {
  setUp(() {
    // appRouter 是全局单例，用例之间会残留上一次的位置；
    // 启动默认页是「压缩」，与 product 行为保持一致。
    appRouter.go('/compress');
  });

  testWidgets('外壳默认进入压缩页并可切换到我的页', (tester) async {
    final container = _container();
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container));
    await tester.pumpAndSettle();

    expect(find.text('No compress tasks yet'), findsOneWidget);

    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();

    // 「我的」现在只有四个入口，主题设置挪进了「设置」页
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('WebDAV configuration'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Theme'), findsOneWidget);
  });

  testWidgets('Android 默认隐藏压缩页：导航少一类，启动页改道同步', (tester) async {
    // 默认平台是 android，但测试跑在桌面上、`Platform.isAndroid` 为 false；
    // 这里把「开关是否生效」直接顶成 true，模拟真机。
    compressRouteHidden.value = false;
    addTearDown(() => compressRouteHidden.value = false);

    final container = ProviderContainer(
      overrides: [
        taskServiceProvider.overrideWithValue(FakeTaskService()),
        remotesProvider.overrideWith((ref) async => const <RemoteConfig>[]),
        hideCompressAppliesProvider.overrideWithValue(true),
        // 不读真实配置文件：widget 测试跑在 fake-async 里，真实 IO 不会完成。
        hideCompressProvider.overrideWith(_CompressHiddenController.new),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container));
    await tester.pumpAndSettle();
    // 可见性是在 provider 构建期写进 `compressRouteHidden` 的，而那时外壳正
    // 在构建路由树；显式再导航一次，让 redirect 在稳定的状态下判定。
    appRouter.go('/compress');
    await tester.pumpAndSettle();

    // 启动页原本是压缩：改道到同步，压缩空态不再出现
    expect(find.text('No compress tasks yet'), findsNothing);
    expect(find.text('No tasks yet'), findsOneWidget);
    // 底部导航没有压缩这一项，顶栏也是同步的「新建任务」
    expect(find.text('Compress'), findsNothing);
    expect(find.text('Sync'), findsWidgets);
    expect(find.byKey(const Key('shell-add-task-mobile')), findsOneWidget);
    expect(find.byKey(const Key('shell-add-compress-mobile')), findsNothing);
  });

  testWidgets('Android 关掉「隐藏压缩页面」后分类与页面回来', (tester) async {
    compressRouteHidden.value = false;
    addTearDown(() => compressRouteHidden.value = false);

    final container = ProviderContainer(
      overrides: [
        taskServiceProvider.overrideWithValue(FakeTaskService()),
        remotesProvider.overrideWith((ref) async => const <RemoteConfig>[]),
        hideCompressAppliesProvider.overrideWithValue(true),
        // 用户已经把开关关掉：设置里存的是 false。
        hideCompressProvider.overrideWith(_CompressShownController.new),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container));
    await tester.pumpAndSettle();

    expect(find.text('No compress tasks yet'), findsOneWidget);
    expect(find.text('Compress'), findsWidgets);
    expect(find.byKey(const Key('shell-add-compress-mobile')), findsOneWidget);
  });

  testWidgets('Android 二级页面不显示外壳顶栏的新建按钮', (tester) async {
    final container = _container();
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Sync').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shell-add-task-mobile')), findsOneWidget);

    await tester.tap(find.byKey(const Key('shell-add-task-mobile')));
    await tester.pumpAndSettle();

    // 创建任务页自带 AppBar，外壳顶栏及其新建按钮不再出现。
    expect(find.byKey(const Key('shell-add-task-mobile')), findsNothing);
    expect(find.byKey(const Key('shell-add-compress-mobile')), findsNothing);
    expect(find.byType(AppBar), findsOneWidget);
  });

  testWidgets('桌面端顶栏承载标题与新建入口，二级页面不遮挡左侧栏', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = _container();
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

    final container = _container();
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

    final container = _container();
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container));
    await tester.pumpAndSettle();

    expect(find.text('Compress'), findsWidgets);
    expect(find.text('Sync'), findsWidgets);
    // 启动即压缩分类：空态 + 顶栏的「新建压缩任务」
    expect(find.text('No compress tasks yet'), findsOneWidget);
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

/// 「开关开启」的假控制器：不等真实设置读取，直接把路由切到隐藏态。
class _CompressHiddenController extends HideCompressController {
  @override
  Future<bool> build() async {
    publishHidden(true);
    return true;
  }
}

/// 「用户已关掉隐藏开关」的假控制器：只关心 UI 是否恢复，不写设置。
class _CompressShownController extends HideCompressController {
  @override
  Future<bool> build() async {
    publishHidden(false);
    return false;
  }
}
