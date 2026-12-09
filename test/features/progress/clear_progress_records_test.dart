import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/features/progress/application/transfer_tasks_controller.dart';
import 'package:qbackup/features/progress/application/run_controller.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/features/progress/presentation/clear_progress_records.dart';
import 'package:qbackup/features/progress/presentation/progress_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/localization_delegates.dart';
import '../../support/memory_run_repository.dart';
import '../../support/tmp_config.dart';

import 'package:qbackup/data/repos/task_repository.dart';

class _FakeRunController extends RunController {
  _FakeRunController(this._initial);

  final RunViewState _initial;
  int dismissCalls = 0;

  @override
  RunViewState build() => _initial;

  @override
  void dismissFinished() {
    dismissCalls++;
    super.dismissFinished();
  }
}

class _FakeTransferTasksController extends TransferTasksController {
  _FakeTransferTasksController(this._initial);

  final TransferTasksState _initial;
  int clearCalls = 0;

  @override
  TransferTasksState build() => _initial;

  @override
  Future<void> clearFinished() async {
    clearCalls++;
  }
}

Task _task() => Task(
  id: 't1',
  name: '照片备份',
  direction: SyncDirection.localToRemoteSync,
  local: const LocalRoot.path('/data'),
  remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
);

RunRecord _record() => RunRecord(
  id: 'run-old',
  taskId: 't1',
  status: RunStatus.success,
  phase: RunPhase.finalize,
  startedAt: DateTime.utc(2026, 12, 1, 8),
  finishedAt: DateTime.utc(2026, 12, 1, 8, 1),
  plannedFiles: 2,
  doneFiles: 2,
  doneBytes: 200,
);

void main() {
  late _FakeRunController runs;
  late _FakeTransferTasksController transfers;
  late MemoryRunRepository history;

  setUp(() async {
    await resetTmpConfig();
    useMemoryConfig();
    history = MemoryRunRepository();
    runs = _FakeRunController(const RunViewState());
    transfers = _FakeTransferTasksController(
      const TransferTasksState(loaded: true),
    );
  });

  /// 「清空」按钮在外壳顶栏，这里只把动作挂在一个按钮上，页面用真的，
  /// 断言才看得到记录有没有真的消失。
  Future<void> pumpHost(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configStoreProvider.overrideWithValue(tmpConfigStore()),
          runRepositoryProvider.overrideWithValue(history),
          runControllerProvider.overrideWith(() => runs),
          transferTasksProvider.overrideWith(() => transfers),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Consumer(
                  builder: (context, ref, _) => TextButton(
                    key: const Key('clear'),
                    onPressed: () => clearProgressRecords(context, ref),
                    child: const Text('清空'),
                  ),
                ),
                const Expanded(child: ProgressPage()),
              ],
            ),
          ),
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('确认后删掉运行记录、收起运行卡片并清空下载记录', (tester) async {
    await TaskRepository(tmpTasks()).insert(_task());
    await history.save(_record());
    await pumpHost(tester);

    expect(find.byKey(const Key('run-status-run-old')), findsOneWidget);

    await tester.tap(find.byKey(const Key('clear')));
    await tester.pumpAndSettle();
    expect(find.text('清空记录'), findsOneWidget);
    expect(find.textContaining('正在进行的任务不受影响'), findsOneWidget);

    await tester.tap(find.byKey(const Key('progress-clear-confirm')));
    await tester.pumpAndSettle();

    expect(await history.listRecent(), isEmpty);
    expect(find.byKey(const Key('run-status-run-old')), findsNothing);
    expect(runs.dismissCalls, 1);
    expect(transfers.clearCalls, 1);
  });

  testWidgets('取消不动任何记录', (tester) async {
    await TaskRepository(tmpTasks()).insert(_task());
    await history.save(_record());
    await pumpHost(tester);

    await tester.tap(find.byKey(const Key('clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(await history.listRecent(), hasLength(1));
    expect(find.byKey(const Key('run-status-run-old')), findsOneWidget);
    expect(runs.dismissCalls, 0);
    expect(transfers.clearCalls, 0);
  });
}
