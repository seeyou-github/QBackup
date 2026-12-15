import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:qbackup/app/providers.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/security/zip_password.dart';
import 'package:qbackup/domain/services/task_service.dart';
import 'package:qbackup/features/compress_tasks/application/compress_task_runner.dart';
import 'package:qbackup/features/compress_tasks/presentation/compress_tasks_page.dart';
import 'package:qbackup/features/progress/application/task_queue_controller.dart';
import 'package:qbackup/features/tasks/application/task_run_result.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/fake_task_queue.dart';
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

/// 配了压缩密码的压缩任务：入队前必须先过口令框。
Task _encryptedCompressTask(String id) => _compressTask(id).copyWith(
  compress: CompressConfig(
    outputPath: '/data/out',
    roots: const [RootSelection(relPath: 'Docs', encrypt: ZipEncryptScope.all)],
    password: ZipPasswordService().create('secret'),
  ),
);

/// 队列里已有任务在运行：新任务会进等待区，触发入队前口令校验。
TaskQueueState _busyQueue() => const TaskQueueState(
  items: [
    TaskQueueItem(
      id: 'q-running',
      taskId: 'running-task',
      taskName: 'running',
      mode: TransferMode.direct,
      direction: SyncDirection.localToRemoteSync,
      status: TaskQueueStatus.running,
    ),
  ],
);

/// 假的压缩执行器：只验证「点了执行会启动」，以及卡片上「执行中…」/结论怎么显示。
///
/// 真实实现会去扫目录、比对快照（见 compress_task_runner_test），页面测试
/// 只关心接线：按钮 → runner → 卡片上的运行态/结论。
class _FakeRunner extends CompressTaskRunner {
  _FakeRunner(this.onRun);

  final TaskRunResult? Function(_FakeRunner self, Task task) onRun;
  int runCalls = 0;
  int cancelCalls = 0;

  @override
  CompressTaskRunState build() => const CompressTaskRunState();

  @override
  Future<TaskRunResult?> run(
    Task task, {
    Future<String?> Function()? requestPassword,
  }) async {
    runCalls++;
    final result = onRun(this, task);
    // 真实实现也在这里写结论；卡片只负责显示 taskRunResults 里那一行。
    if (result != null) {
      ref.read(taskRunResultsProvider.notifier).record(task.id, result);
    }
    return result;
  }

  @override
  void cancel() => cancelCalls++;
}

Future<GoRouter> _pump(
  WidgetTester tester, {
  required TaskService service,
  CompressTaskRunner? runs,
  FakeTaskQueueController? queue,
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
      overrides: [
        taskServiceProvider.overrideWithValue(service),
        if (runs != null) compressTaskRunnerProvider.overrideWith(() => runs),
        taskQueueProvider.overrideWith(
          () => queue ?? FakeTaskQueueController(),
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
  await tester.pumpAndSettle();
  return router;
}

void main() {
  testWidgets('只列压缩任务，卡片上有执行按钮', (tester) async {
    final service = FakeTaskService([_syncTask('s1'), _compressTask('c1')]);
    await _pump(tester, service: service);

    expect(find.text('压缩任务'), findsOneWidget);
    expect(find.text('同步任务'), findsNothing);
    expect(find.text('把 Docs 压成 zip'), findsOneWidget);
    // 执行按钮在更多按钮左边，样式与同步页一致。
    expect(find.byKey(const Key('compress-task-run-c1')), findsOneWidget);
    expect(find.byKey(const Key('compress-task-more-c1')), findsOneWidget);
    expect(
      tester.getCenter(find.byKey(const Key('compress-task-run-c1'))).dx,
      lessThan(
        tester.getCenter(find.byKey(const Key('compress-task-more-c1'))).dx,
      ),
    );
  });

  testWidgets('点执行会启动任务，按钮下方只写「执行中…」', (tester) async {
    final service = FakeTaskService([_compressTask('c1')]);
    final runs = _FakeRunner((self, task) {
      self.state = CompressTaskRunState(
        task: task,
        taskName: task.name,
        running: true,
        progress: 0.25,
        done: 1,
        total: 4,
      );
      return null;
    });
    // 卡片只负责入队；队列替身把「入队」转交给压缩执行器，并接住停止。
    final queue = FakeTaskQueueController(
      onEnqueue: (task) => runs.run(task),
      onCancel: runs.cancel,
    );
    await _pump(tester, service: service, runs: runs, queue: queue);

    await tester.tap(find.byKey(const Key('compress-task-run-c1')));
    await tester.pumpAndSettle();

    expect(queue.enqueued, ['c1']);
    expect(runs.runCalls, 1);
    // 运行中：按钮变成「停止」，下面只写一句「执行中…」。
    expect(find.byKey(const Key('compress-task-stop-c1')), findsOneWidget);
    expect(find.byKey(const Key('compress-task-running-c1')), findsOneWidget);
    expect(find.text('执行中…'), findsOneWidget);
    // 卡片上不再摆进度条与百分比：那些在进度页顶部那张卡上。
    expect(find.byKey(const Key('compress-task-percent-c1')), findsNothing);
    expect(find.text('25%'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byKey(const Key('compress-task-result-c1')), findsNothing);

    await tester.tap(find.byKey(const Key('compress-task-stop-c1')));
    expect(queue.cancelCalls, 1);
    expect(runs.cancelCalls, 1);
  });

  testWidgets('执行结束在按钮下方给出结论', (tester) async {
    final service = FakeTaskService([_compressTask('c1')]);
    final runs = _FakeRunner((self, task) {
      // 结论由执行器写进 taskRunResults；卡片只负责显示。
      return const TaskRunResult(outcome: TaskRunOutcome.success, bytes: 300);
    });
    final queue = FakeTaskQueueController(
      onEnqueue: (task) => runs.run(task),
      onCancel: runs.cancel,
    );
    await _pump(tester, service: service, runs: runs, queue: queue);

    await tester.tap(find.byKey(const Key('compress-task-run-c1')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('compress-task-result-c1')), findsOneWidget);
    expect(find.textContaining('执行成功'), findsOneWidget);
  });

  testWidgets('进入详情页后清掉执行按钮下方的结果文字', (tester) async {
    final service = FakeTaskService([_compressTask('c1')]);
    final runs = _FakeRunner(
      (self, task) =>
          const TaskRunResult(outcome: TaskRunOutcome.success, bytes: 300),
    );
    final queue = FakeTaskQueueController(
      onEnqueue: (task) => runs.run(task),
      onCancel: runs.cancel,
    );
    final router = await _pump(
      tester,
      service: service,
      runs: runs,
      queue: queue,
    );

    await tester.tap(find.byKey(const Key('compress-task-run-c1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('compress-task-result-c1')), findsOneWidget);

    await tester.tap(find.byKey(const Key('compress-task-card-c1')));
    await tester.pumpAndSettle();
    expect(find.text('detail:压缩任务'), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('compress-task-result-c1')), findsNothing);
  });

  testWidgets('队列空闲：配置压缩密码的任务直接入队，不立即弹口令框', (tester) async {
    final service = FakeTaskService([_encryptedCompressTask('c1')]);
    final queue = FakeTaskQueueController(onEnqueue: (_) async => null);
    await _pump(tester, service: service, queue: queue);

    await tester.tap(find.byKey(const Key('compress-task-run-c1')));
    await tester.pumpAndSettle();

    // 队列空闲会立即开始：保留按需口令逻辑，不在点击时立刻打扰。
    expect(find.text('输入压缩密码'), findsNothing);
    expect(queue.enqueued, ['c1']);
    expect(queue.passwordRequests, hasLength(1));
    expect(queue.passwordRequests.single, isNotNull);
  });

  testWidgets('队列已有任务：配置压缩密码的任务入队前先弹口令框，取消就不入队', (tester) async {
    final service = FakeTaskService([_encryptedCompressTask('c1')]);
    final queue = FakeTaskQueueController(
      initial: _busyQueue(),
      onEnqueue: (_) async => null,
    );
    await _pump(tester, service: service, queue: queue);

    await tester.tap(find.byKey(const Key('compress-task-run-c1')));
    await tester.pumpAndSettle();

    expect(find.text('输入压缩密码'), findsOneWidget);
    expect(queue.enqueued, isEmpty);

    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();

    expect(find.text('输入压缩密码'), findsNothing);
    expect(queue.enqueued, isEmpty);
    // 取消之后按钮恢复可点（没卡在入队状态）。
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('compress-task-run-c1')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('队列已有任务：口令正确才入队，并把口令带进队列项', (tester) async {
    final service = FakeTaskService([_encryptedCompressTask('c1')]);
    final queue = FakeTaskQueueController(
      initial: _busyQueue(),
      onEnqueue: (_) async => null,
    );
    await _pump(tester, service: service, queue: queue);

    await tester.tap(find.byKey(const Key('compress-task-run-c1')));
    await tester.pumpAndSettle();
    expect(find.text('输入压缩密码'), findsOneWidget);

    // 错口令不关闭弹框、不入队。
    await tester.enterText(
      find.byKey(const Key('password-prompt-field')),
      'wrong',
    );
    await tester.tap(find.byKey(const Key('password-prompt-submit')));
    await tester.pumpAndSettle();
    expect(find.text('输入压缩密码'), findsOneWidget);
    expect(queue.enqueued, isEmpty);

    await tester.enterText(
      find.byKey(const Key('password-prompt-field')),
      'secret',
    );
    await tester.tap(find.byKey(const Key('password-prompt-submit')));
    await tester.pumpAndSettle();

    expect(find.text('输入压缩密码'), findsNothing);
    expect(queue.enqueued, ['c1']);
    expect(queue.passwordRequests, hasLength(1));
    expect(await queue.passwordRequests.single!(), 'secret');
  });

  testWidgets('已在等待队列：压缩卡片执行按钮显示「已在队列」且不能再点', (tester) async {
    final service = FakeTaskService([_compressTask('c1')]);
    final queue = FakeTaskQueueController(
      initial: const TaskQueueState(
        items: [
          TaskQueueItem(
            id: 'q4',
            taskId: 'c1',
            taskName: '压缩任务',
            mode: TransferMode.compress,
            direction: SyncDirection.localToRemoteCopy,
          ),
        ],
      ),
    );
    await _pump(tester, service: service, queue: queue);

    expect(find.text('已在队列'), findsOneWidget);
    expect(find.text('执行'), findsNothing);
    final button = tester.widget<FilledButton>(
      find.byKey(const Key('compress-task-run-c1')),
    );
    expect(button.onPressed, isNull);
    expect(queue.enqueued, isEmpty);
  });

  testWidgets('点击条目进入详情页', (tester) async {
    final service = FakeTaskService([_compressTask('c1')]);
    await _pump(tester, service: service);

    await tester.tap(find.byKey(const Key('compress-task-card-c1')));
    await tester.pumpAndSettle();

    expect(find.text('detail:压缩任务'), findsOneWidget);
  });

  testWidgets('更多菜单是编辑 / 删除', (tester) async {
    final service = FakeTaskService([_compressTask('c1')]);
    await _pump(tester, service: service);

    await tester.tap(find.byKey(const Key('compress-task-more-c1')));
    await tester.pumpAndSettle();

    expect(find.text('编辑压缩任务'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    expect(find.text('检测变化'), findsNothing);
    // 「置顶」已下线：顺序由任务名称决定，不再提供手工排序。
    expect(find.text('置顶'), findsNothing);

    await tester.tap(find.text('编辑压缩任务'));
    await tester.pumpAndSettle();
    expect(find.text('edit:压缩任务'), findsOneWidget);
  });

  testWidgets('更多菜单贴着按钮弹出，不跟着顶栏下移', (tester) async {
    // 外壳把顶栏画在页面 Overlay 之外（Column + Expanded(Navigator)），
    // 锚点用的是窗口坐标、showMenu 用的是 Overlay 坐标，两者差一个顶栏高度。
    // 这个夹具刻意还原结构，否则测试窗口里 Overlay 顶在 0，量不出这个偏差。
    final service = FakeTaskService([_compressTask('c1')]);
    // 测试默认平台是 Android，走的是底部面板；这里要的是桌面浮层。
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [taskServiceProvider.overrideWithValue(service)],
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Column(
            children: [
              const SizedBox(height: 64, width: double.infinity),
              Expanded(
                child: Navigator(
                  onGenerateRoute: (_) => MaterialPageRoute<void>(
                    builder: (_) => const CompressTasksPage(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final button = find.byKey(const Key('compress-task-more-c1'));
    await tester.tap(button);
    await tester.pumpAndSettle();

    final buttonRect = tester.getRect(button);
    final items = find.byType(PopupMenuItem<String>);
    expect(items, findsNWidgets(2));
    final menuRect = tester
        .getRect(items.last)
        .expandToInclude(tester.getRect(items.first));
    // 竖直：紧贴按钮下沿（只留一点点间隙），不是被顶栏高度顶下去。
    expect(menuRect.top - buttonRect.bottom, inInclusiveRange(0, 16));
    // 水平：右边缘与按钮右边缘对齐，而不是向右铺到窗口边再被挤回来。
    expect((menuRect.right - buttonRect.right).abs(), lessThanOrEqualTo(16));
  });

  testWidgets('空列表引导新建', (tester) async {
    await _pump(tester, service: FakeTaskService());

    expect(find.text('还没有压缩任务'), findsOneWidget);
    await tester.tap(find.text('新建压缩任务'));
    await tester.pumpAndSettle();
    expect(find.text('edit:new'), findsOneWidget);
  });

  testWidgets('删除会写回任务服务', (tester) async {
    final service = FakeTaskService([
      _compressTask('c1', name: 'A'),
      _compressTask('c2', name: 'B'),
    ]);
    await _pump(tester, service: service);

    await tester.tap(find.byKey(const Key('compress-task-more-c2')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(find.text('删除压缩任务'), findsOneWidget);
    // 确认按钮也叫「删除」，此时菜单已关，剩下的就是对话框那颗。
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();

    expect(service.deleted, ['c2']);
  });
}
