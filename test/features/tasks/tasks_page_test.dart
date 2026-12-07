import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/app/providers.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/run_repository.dart';
import 'package:qbackup/data/repos/task_repository.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/services/task_service.dart';
import 'package:qbackup/features/progress/application/run_controller.dart';
import 'package:qbackup/features/tasks/presentation/tasks_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/fakes.dart';
import '../../support/localization_delegates.dart';

Task _task(String id, {String? name}) => Task(
  id: id,
  name: name ?? id,
  direction: SyncDirection.localToRemoteSync,
  local: const LocalRoot.path('/data'),
  remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 1),
);

Widget _app({
  required TaskService service,
  List<RemoteConfig> remotes = const [],
  AppDatabase? database,
}) {
  database ??= AppDatabase(executor: NativeDatabase.memory());
  return ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(database),
      taskServiceProvider.overrideWithValue(service),
      remotesProvider.overrideWith((ref) async => remotes),
    ],
    child: MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const TasksPage(),
    ),
  );
}

/// 只记录 start 调用、不真的跑一次同步的运行控制器。
class _FakeRunController extends RunController {
  _FakeRunController({this.view = const RunViewState()});

  /// 执行结束后「界面上看到」的状态；用来模拟各种收尾结果。
  final RunViewState view;
  final started = <String>[];
  int retriedManifest = 0;

  @override
  RunViewState build() => view;

  @override
  Future<void> start(Task task, {String? password}) async {
    // 故意不置 running：运行中的按钮是无限动画，pumpAndSettle 会一直等下去。
    started.add(task.id);
  }

  @override
  Future<bool> retryManifest() async {
    retriedManifest++;
    return true;
  }
}

Widget _routerApp({
  required TaskService service,
  List<RemoteConfig> remotes = const [],
  AppDatabase? database,
  RunController? runController,
}) {
  database ??= AppDatabase(executor: NativeDatabase.memory());
  final router = GoRouter(
    initialLocation: '/tasks',
    routes: [
      GoRoute(path: '/tasks', builder: (_, _) => const TasksPage()),
      GoRoute(
        path: '/tasks/edit',
        builder: (_, _) => const Scaffold(body: Text('editor')),
      ),
      GoRoute(
        path: '/progress',
        builder: (_, _) => const Scaffold(body: Text('progress-page')),
      ),
      GoRoute(
        path: '/tasks/diff',
        builder: (_, _) => const Scaffold(body: Text('diff-page')),
      ),
    ],
  );
  return ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(database),
      taskServiceProvider.overrideWithValue(service),
      remotesProvider.overrideWith((ref) async => remotes),
      if (runController != null)
        runControllerProvider.overrideWith(() => runController),
    ],
    child: MaterialApp.router(
      routerConfig: router,
      locale: const Locale('zh'),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
    ),
  );
}

void main() {
  testWidgets('shows empty state when no tasks exist', (tester) async {
    await tester.pumpWidget(_app(service: FakeTaskService()));
    await tester.pumpAndSettle();

    expect(find.text('还没有任务'), findsOneWidget);
    expect(find.text('新建任务'), findsWidgets);
  });

  testWidgets('renders task card with name, run button and more menu', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(service: FakeTaskService([_task('a', name: '照片备份')])),
    );
    await tester.pumpAndSettle();

    expect(find.text('照片备份'), findsOneWidget);
    expect(find.text('执行'), findsOneWidget);
    expect(find.byKey(const Key('task-more-a')), findsOneWidget);

    // 方向/模式标签与「状态 · 时间」都已从列表项移除，只在详情与进度页展示。
    expect(find.text('同步 本地→远端'), findsNothing);
    expect(find.text('直接同步'), findsNothing);
    // 「检测差异」也不再占一行按钮，改放进更多菜单里。
    expect(find.text('检测差异'), findsNothing);
  });

  testWidgets('more menu lists diff, edit, pin and delete', (tester) async {
    await tester.pumpWidget(_app(service: FakeTaskService([_task('a')])));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('task-more-a')));
    await tester.pumpAndSettle();

    expect(find.text('检测差异'), findsOneWidget);
    expect(find.text('编辑任务'), findsOneWidget);
    expect(find.text('置顶'), findsOneWidget);
    expect(find.text('删除任务'), findsOneWidget);
    // 运行中才有的停止入口不再出现在菜单里，交给右侧按钮。
    expect(find.text('停止'), findsNothing);
  });

  testWidgets('pin moves the task to the top', (tester) async {
    final service = FakeTaskService([_task('a'), _task('b')]);
    await tester.pumpWidget(_app(service: service));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('task-more-b')));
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

  testWidgets('pin is disabled for the task already on top', (tester) async {
    final service = FakeTaskService([_task('a'), _task('b')]);
    await tester.pumpWidget(_app(service: service));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('task-more-a')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('置顶'));
    await tester.pumpAndSettle();

    expect(service.reorderCalls, isEmpty);
  });

  testWidgets('delete asks for confirmation and removes the task', (
    tester,
  ) async {
    final service = FakeTaskService([_task('a')]);
    await tester.pumpWidget(_app(service: service));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('task-more-a')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除任务').last);
    await tester.pumpAndSettle();
    expect(find.text('将删除本地任务配置，不会删除远端数据。'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(service.deleted, isEmpty);

    await tester.tap(find.byKey(const Key('task-more-a')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除任务').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();

    expect(service.deleted, ['a']);
    expect(find.text('还没有任务'), findsOneWidget);
  });

  testWidgets('interrupted run offers resume', (tester) async {
    final db = AppDatabase(executor: NativeDatabase.memory());
    final task = _task('a', name: '照片备份');
    await TaskRepository(db).insert(task);
    final runs = RunRepository(db);
    await runs.save(
      RunRecord(
        id: 'run-old',
        taskId: 'a',
        status: RunStatus.interrupted,
        phase: RunPhase.transfer,
        startedAt: DateTime.utc(2026, 1, 2),
      ),
    );
    await tester.pumpWidget(
      _routerApp(service: FakeTaskService([task]), database: db),
    );
    await tester.pumpAndSettle();

    // 中断状态不再单独占一行文字，靠按钮文案「继续」表达。
    expect(find.text('继续'), findsOneWidget);

    // 菜单里不再提供「放弃运行」：中断的运行要么继续，要么直接删任务。
    await tester.tap(find.byKey(const Key('task-more-a')));
    await tester.pumpAndSettle();
    expect(find.text('放弃运行'), findsNothing);
    expect(find.text('编辑任务'), findsOneWidget);
  });

  testWidgets('shows load error and retries', (tester) async {
    final service = FakeTaskService()..failList = true;
    await tester.pumpWidget(_app(service: service));
    await tester.pumpAndSettle();

    expect(find.text('加载失败'), findsOneWidget);
    expect(find.text('db.fail'), findsOneWidget);

    service.failList = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(find.text('还没有任务'), findsOneWidget);
  });

  testWidgets('点击执行后不自动跳到进度页', (tester) async {
    final run = _FakeRunController();
    await tester.pumpWidget(
      _routerApp(service: FakeTaskService([_task('a')]), runController: run),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('执行'));
    await tester.pumpAndSettle();

    expect(run.started, ['a']);
    expect(find.text('progress-page'), findsNothing);
    expect(find.text('diff-page'), findsNothing);
    expect(find.text('执行'), findsOneWidget);
  });

  testWidgets('运行中只在执行按钮下方写「执行中…」', (tester) async {
    final task = _task('a');
    final run = _FakeRunController(
      view: RunViewState(task: task, running: true),
    );
    await tester.pumpWidget(
      _routerApp(service: FakeTaskService([task]), runController: run),
    );
    await tester.pumpAndSettle();

    // 按钮变成「停止」，下方只有一句「执行中…」。
    expect(find.byKey(const Key('task-stop-a')), findsOneWidget);
    expect(find.byKey(const Key('task-running-a')), findsOneWidget);
    expect(find.text('执行中…'), findsOneWidget);
    // 卡片上不再摆进度控件：进度、网速、剩余时间都在进度页顶部那张卡上。
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
      tester.getTopLeft(find.byKey(const Key('task-running-a'))).dy,
      greaterThan(
        tester.getBottomLeft(find.byKey(const Key('task-stop-a'))).dy,
      ),
    );
  });

  testWidgets('点击卡片非按钮区域直接进入检测差异', (tester) async {
    await tester.pumpWidget(
      _routerApp(service: FakeTaskService([_task('a', name: '照片备份')])),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('照片备份'));
    await tester.pumpAndSettle();

    expect(find.text('diff-page'), findsOneWidget);
  });

  testWidgets('点更多菜单不会顺带进入差异页', (tester) async {
    await tester.pumpWidget(_app(service: FakeTaskService([_task('a')])));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('task-more-a')));
    await tester.pumpAndSettle();

    // 菜单在浮层里，卡片本身没被点开（这里没有 router，真跳转会抛异常）。
    expect(find.text('检测差异'), findsOneWidget);
  });

  testWidgets('new task button opens the editor', (tester) async {
    await tester.pumpWidget(_routerApp(service: FakeTaskService()));
    await tester.pumpAndSettle();

    // 新建入口在空状态里（桌面上还有一个顶栏图标，这里只验证页面内的按钮）
    await tester.tap(find.widgetWithText(FilledButton, '新建任务'));
    await tester.pumpAndSettle();

    expect(find.text('editor'), findsOneWidget);
  });

  testWidgets('清单写失败时弹框，点重试只补写清单', (tester) async {
    final record = RunRecord(
      id: 'r1',
      taskId: 'a',
      status: RunStatus.partial,
      phase: RunPhase.finalize,
      startedAt: DateTime.utc(2026, 12, 1),
      error: const AppErrorSummary(code: manifestErrorCode),
    );
    final run = _FakeRunController(view: RunViewState(record: record));

    await tester.pumpWidget(
      _routerApp(service: FakeTaskService([_task('a')]), runController: run),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('执行'));
    await tester.pumpAndSettle();

    // 说清楚「文件都在，只是清单没写」，别让用户以为备份失败了。
    expect(find.text('文件已传输完成，校验清单未写入'), findsOneWidget);
    await tester.tap(find.text('重试写入'));
    await tester.pumpAndSettle();

    expect(run.retriedManifest, 1);
    // 成功不弹底部提示。
    expect(find.text('校验清单已补写完成'), findsNothing);
  });

  testWidgets('正常结束时不弹清单补写框', (tester) async {
    final record = RunRecord(
      id: 'r1',
      taskId: 'a',
      status: RunStatus.success,
      phase: RunPhase.finalize,
      startedAt: DateTime.utc(2026, 12, 1),
    );
    final run = _FakeRunController(view: RunViewState(record: record));

    await tester.pumpWidget(
      _routerApp(service: FakeTaskService([_task('a')]), runController: run),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('执行'));
    await tester.pumpAndSettle();

    expect(find.text('文件已传输完成，校验清单未写入'), findsNothing);
    expect(run.retriedManifest, 0);
  });

  testWidgets('执行成功后在执行按钮下方显示绿色结果', (tester) async {
    final record = RunRecord(
      id: 'r1',
      taskId: 'a',
      status: RunStatus.success,
      phase: RunPhase.finalize,
      startedAt: DateTime.utc(2026, 12, 1),
      plannedFiles: 2,
      doneFiles: 2,
      doneBytes: 2048,
    );
    final run = _FakeRunController(view: RunViewState(record: record));

    await tester.pumpWidget(
      _routerApp(service: FakeTaskService([_task('a')]), runController: run),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('task-result-a')), findsNothing);

    await tester.tap(find.text('执行'));
    await tester.pumpAndSettle();

    final label = find.byKey(const Key('task-result-a'));
    expect(label, findsOneWidget);
    final text = tester.widget<Text>(
      find.descendant(of: label, matching: find.byType(Text)),
    );
    expect(text.data, '执行成功 · 2 个文件 · 2.0 KB');
    expect(text.style?.color, Colors.green.shade700);
    // 结果贴在按钮下方：纵向位置在执行按钮之下。
    expect(
      tester.getTopLeft(label).dy,
      greaterThan(tester.getTopLeft(find.byKey(const Key('task-run-a'))).dy),
    );
  });

  testWidgets('执行失败时显示红色错误码', (tester) async {
    final record = RunRecord(
      id: 'r1',
      taskId: 'a',
      status: RunStatus.failed,
      phase: RunPhase.transfer,
      startedAt: DateTime.utc(2026, 12, 1),
      plannedFiles: 2,
      doneFiles: 1,
      error: const AppErrorSummary(code: 'webdav.timeout'),
    );
    final run = _FakeRunController(view: RunViewState(record: record));

    await tester.pumpWidget(
      _routerApp(service: FakeTaskService([_task('a')]), runController: run),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('执行'));
    await tester.pumpAndSettle();

    final label = find.byKey(const Key('task-result-a'));
    final text = tester.widget<Text>(
      find.descendant(of: label, matching: find.byType(Text)),
    );
    expect(text.data, '执行失败：webdav.timeout');
    expect(
      text.style?.color,
      Theme.of(tester.element(label)).colorScheme.error,
    );
  });

  testWidgets('取消执行显示灰色结果，不当作失败', (tester) async {
    final record = RunRecord(
      id: 'r1',
      taskId: 'a',
      status: RunStatus.cancelled,
      phase: RunPhase.transfer,
      startedAt: DateTime.utc(2026, 12, 1),
    );
    final run = _FakeRunController(
      view: RunViewState(record: record, errorCode: 'run.cancelled'),
    );

    await tester.pumpWidget(
      _routerApp(service: FakeTaskService([_task('a')]), runController: run),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('执行'));
    await tester.pumpAndSettle();

    final label = find.byKey(const Key('task-result-a'));
    final text = tester.widget<Text>(
      find.descendant(of: label, matching: find.byType(Text)),
    );
    expect(text.data, '已取消');
    expect(
      text.style?.color,
      Theme.of(tester.element(label)).colorScheme.onSurfaceVariant,
    );
  });
}
