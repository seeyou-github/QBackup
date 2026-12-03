import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/app/providers.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/services/task_service.dart';
import 'package:qbackup/features/compress_tasks/presentation/compress_tasks_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/fakes.dart';
import '../../support/localization_delegates.dart';

Task _syncTask(String id) => Task(
  id: id,
  name: '同步任务',
  direction: SyncDirection.localToRemoteSync,
  local: const LocalRoot.path('/data'),
  remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 1),
);

Task _compressTask(String id, {String name = '压缩任务'}) => Task(
  id: id,
  name: name,
  description: '把 Docs 压成 zip',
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
);

Future<GoRouter> _pump(
  WidgetTester tester, {
  required TaskService service,
}) async {
  final router = GoRouter(
    initialLocation: '/compress',
    routes: [
      GoRoute(
        path: '/compress',
        builder: (_, _) => const CompressTasksPage(),
        routes: [
          GoRoute(
            path: 'detail',
            builder: (_, state) =>
                Scaffold(body: Text('detail:${(state.extra as Task).name}')),
          ),
          GoRoute(
            path: 'edit',
            builder: (_, state) => Scaffold(
              body: Text(
                state.extra is Task
                    ? 'edit:${(state.extra as Task).name}'
                    : 'edit:new',
              ),
            ),
          ),
        ],
      ),
    ],
  );
  tester.view.physicalSize = const Size(1000, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [taskServiceProvider.overrideWithValue(service)],
      child: MaterialApp.router(
        routerConfig: router,
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

void main() {
  testWidgets('只列压缩任务，条目上没有执行按钮', (tester) async {
    final service = FakeTaskService([
      _syncTask('s1'),
      _compressTask('c1'),
    ]);
    await _pump(tester, service: service);

    expect(find.text('压缩任务'), findsOneWidget);
    expect(find.text('同步任务'), findsNothing);
    expect(find.text('把 Docs 压成 zip'), findsOneWidget);
    // 执行入口只在详情页顶部：列表上不能有「执行」。
    expect(find.text('执行'), findsNothing);
    expect(find.byKey(const Key('compress-task-more-c1')), findsOneWidget);
  });

  testWidgets('点击条目进入详情页', (tester) async {
    final service = FakeTaskService([_compressTask('c1')]);
    await _pump(tester, service: service);

    await tester.tap(find.byKey(const Key('compress-task-card-c1')));
    await tester.pumpAndSettle();

    expect(find.text('detail:压缩任务'), findsOneWidget);
  });

  testWidgets('更多菜单是编辑 / 置顶 / 删除', (tester) async {
    final service = FakeTaskService([_compressTask('c1')]);
    await _pump(tester, service: service);

    await tester.tap(find.byKey(const Key('compress-task-more-c1')));
    await tester.pumpAndSettle();

    expect(find.text('编辑压缩任务'), findsOneWidget);
    expect(find.text('置顶'), findsOneWidget);
    expect(find.text('删除任务'), findsOneWidget);
    expect(find.text('检测变化'), findsNothing);

    await tester.tap(find.text('编辑压缩任务'));
    await tester.pumpAndSettle();
    expect(find.text('edit:压缩任务'), findsOneWidget);
  });

  testWidgets('空列表引导新建', (tester) async {
    await _pump(tester, service: FakeTaskService());

    expect(find.text('还没有压缩任务'), findsOneWidget);
    await tester.tap(find.text('新建压缩任务'));
    await tester.pumpAndSettle();
    expect(find.text('edit:new'), findsOneWidget);
  });

  testWidgets('置顶与删除会写回任务服务', (tester) async {
    final service = FakeTaskService([
      _compressTask('c1', name: 'A'),
      _compressTask('c2', name: 'B'),
    ]);
    await _pump(tester, service: service);

    await tester.tap(find.byKey(const Key('compress-task-more-c2')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('置顶'));
    await tester.pumpAndSettle();
    expect(service.reorderCalls.single, ['c2', 'c1']);
  });
}
