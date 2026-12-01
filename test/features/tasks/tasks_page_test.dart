import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/app/providers.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/services/task_service.dart';
import 'package:qbackup/features/tasks/presentation/tasks_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

Task _task(String id, {String? name}) => Task(
  id: id,
  name: name ?? id,
  direction: SyncDirection.localToRemoteSync,
  local: const LocalRoot.path('/data'),
  remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 1),
);

class _FakeTaskService implements TaskService {
  _FakeTaskService(List<Task> tasks) : tasks = List.of(tasks);

  List<Task> tasks;
  bool failList = false;
  final List<List<String>> reorderCalls = [];
  final List<String> deleted = [];

  @override
  Future<List<Task>> list() async {
    if (failList) {
      throw const AppError(AppErrorCategory.internal, code: 'db.fail');
    }
    return List.of(tasks);
  }

  @override
  Future<Task> create(Task draft) async {
    tasks.add(draft);
    return draft;
  }

  @override
  Future<Task> update(Task task) async => task;

  @override
  Future<void> delete(String id) async {
    deleted.add(id);
    tasks.removeWhere((task) => task.id == id);
  }

  @override
  Future<void> reorder(List<String> idsInOrder) async {
    reorderCalls.add(List.of(idsInOrder));
    tasks = [
      for (final id in idsInOrder) tasks.firstWhere((task) => task.id == id),
    ];
  }
}

Widget _app({
  required TaskService service,
  List<RemoteConfig> remotes = const [],
}) {
  return ProviderScope(
    overrides: [
      taskServiceProvider.overrideWithValue(service),
      remotesProvider.overrideWith((ref) async => remotes),
    ],
    child: MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const TasksPage(),
    ),
  );
}

Widget _routerApp({
  required TaskService service,
  List<RemoteConfig> remotes = const [],
}) {
  final router = GoRouter(
    initialLocation: '/tasks',
    routes: [
      GoRoute(path: '/tasks', builder: (_, _) => const TasksPage()),
      GoRoute(
        path: '/tasks/edit',
        builder: (_, _) => const Scaffold(body: Text('editor')),
      ),
    ],
  );
  return ProviderScope(
    overrides: [
      taskServiceProvider.overrideWithValue(service),
      remotesProvider.overrideWith((ref) async => remotes),
    ],
    child: MaterialApp.router(
      routerConfig: router,
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
    ),
  );
}

void main() {
  testWidgets('shows empty state when no tasks exist', (tester) async {
    await tester.pumpWidget(_app(service: _FakeTaskService(const [])));
    await tester.pumpAndSettle();

    expect(find.text('还没有任务'), findsOneWidget);
    expect(find.text('新建任务'), findsWidgets);
  });

  testWidgets('renders task card with name and chips', (tester) async {
    await tester.pumpWidget(
      _app(service: _FakeTaskService([_task('a', name: '照片备份')])),
    );
    await tester.pumpAndSettle();

    expect(find.text('照片备份'), findsOneWidget);
    expect(find.text('同步 本地→远端'), findsOneWidget);
    expect(find.text('直接同步'), findsOneWidget);
    expect(find.text('检测差异'), findsOneWidget);
    expect(find.text('执行'), findsOneWidget);
  });

  testWidgets('pin moves the task to the top', (tester) async {
    final service = _FakeTaskService([_task('a'), _task('b')]);
    await tester.pumpWidget(_app(service: service));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PopupMenuButton<String>).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('置顶'));
    await tester.pumpAndSettle();

    expect(service.reorderCalls, [
      ['b', 'a'],
    ]);
    expect(
      tester.getTopLeft(find.text('b')).dy,
      lessThan(tester.getTopLeft(find.text('a')).dy),
    );
  });

  testWidgets('delete asks for confirmation and removes the task', (
    tester,
  ) async {
    final service = _FakeTaskService([_task('a')]);
    await tester.pumpWidget(_app(service: service));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除任务').last);
    await tester.pumpAndSettle();
    expect(find.text('将删除本地任务配置，不会删除远端数据。'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(service.deleted, isEmpty);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除任务').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();

    expect(service.deleted, ['a']);
    expect(find.text('还没有任务'), findsOneWidget);
  });

  testWidgets('shows load error and retries', (tester) async {
    final service = _FakeTaskService(const [])..failList = true;
    await tester.pumpWidget(_app(service: service));
    await tester.pumpAndSettle();

    expect(find.text('加载失败'), findsOneWidget);
    expect(find.text('db.fail'), findsOneWidget);

    service.failList = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(find.text('还没有任务'), findsOneWidget);
  });

  testWidgets('new task button opens the editor', (tester) async {
    await tester.pumpWidget(_routerApp(service: _FakeTaskService(const [])));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();

    expect(find.text('editor'), findsOneWidget);
  });
}
