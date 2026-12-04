import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/data/db/app_database.dart';
import 'package:qbackup/data/repos/run_repository.dart';
import 'package:qbackup/data/repos/task_repository.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/run/progress.dart';
import 'package:qbackup/features/progress/application/run_controller.dart';
import 'package:qbackup/features/progress/presentation/progress_page.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/localization_delegates.dart';

class _FakeRunController extends RunController {
  _FakeRunController(this._initial);

  final RunViewState _initial;
  int cancelCalls = 0;
  int manifestRetries = 0;

  @override
  RunViewState build() => _initial;

  @override
  void cancel() => cancelCalls++;

  @override
  Future<bool> retryManifest() async {
    manifestRetries++;
    return true;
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

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
  });
  tearDown(() => db.close());

  Future<void> pumpPage(WidgetTester tester, _FakeRunController fake) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          runControllerProvider.overrideWith(() => fake),
        ],
        child: MaterialApp(
          home: const ProgressPage(),
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('running view shows phase, progress and cancel action', (
    tester,
  ) async {
    final controllerState = RunViewState(
      task: _task(),
      running: true,
      progress: const RunProgress(
        phase: RunPhase.transfer,
        totalFiles: 4,
        doneFiles: 2,
        failedFiles: 1,
        totalBytes: 200,
        doneBytes: 100,
        speed: 50,
      ),
      log: const [
        RunLogEvent.phase(RunPhase.scan),
        RunLogEvent.file('a.txt', true),
        RunLogEvent.file('b.txt', false),
      ],
    );
    final fake = _FakeRunController(controllerState);
    await pumpPage(tester, fake);

    expect(find.text('照片备份 · 传输'), findsOneWidget);
    expect(find.text('2/4 个文件'), findsOneWidget);
    expect(find.text('取消运行'), findsOneWidget);

    // 网络传输四项：已完成/总大小、百分比、1 秒平均网速、剩余时间。
    expect(find.text('100 B / 200 B'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('网速 50 B/s'), findsOneWidget);
    expect(find.text('剩余 00:02'), findsOneWidget);

    await tester.tap(find.text('日志'));
    await tester.pumpAndSettle();
    expect(find.text('完成：a.txt'), findsOneWidget);
    expect(find.text('失败：b.txt'), findsOneWidget);

    await tester.tap(find.text('取消运行'));
    expect(fake.cancelCalls, 1);
  });

  testWidgets('远端下载在进度页显示标题、文件数与结果', (tester) async {
    final state = RunViewState(
      label: 'Test-src',
      running: true,
      progress: const RunProgress(
        phase: RunPhase.transfer,
        totalFiles: 3,
        doneFiles: 1,
        failedFiles: 0,
        totalBytes: 300,
        doneBytes: 100,
        speed: 20,
      ),
      log: const [
        RunLogEvent.phase(RunPhase.transfer),
        RunLogEvent.file('Test-src/a.txt', true),
      ],
    );
    await pumpPage(tester, _FakeRunController(state));

    // 没有 Task / RunRecord 时用 label 当标题。
    expect(find.text('Test-src · 传输'), findsOneWidget);
    expect(find.text('1/3 个文件'), findsOneWidget);
    // 下载同样给大小/百分比/网速/剩余时间。
    expect(find.text('100 B / 300 B'), findsOneWidget);
    expect(find.text('网速 20 B/s'), findsOneWidget);
    expect(find.text('剩余 00:10'), findsOneWidget);
  });

  testWidgets('速度未知时剩余时间给出占位而不是空着', (tester) async {
    final state = RunViewState(
      label: 'Test-src',
      running: true,
      progress: const RunProgress(
        phase: RunPhase.transfer,
        totalFiles: 3,
        doneFiles: 1,
        failedFiles: 0,
        totalBytes: 300,
        doneBytes: 100,
        speed: 0,
      ),
    );
    await pumpPage(tester, _FakeRunController(state));

    expect(find.text('剩余 --:--'), findsOneWidget);
  });

  testWidgets('压缩阶段不把压缩吞吐说成网速', (tester) async {
    final state = RunViewState(
      task: _task(),
      running: true,
      progress: const RunProgress(
        phase: RunPhase.compress,
        totalFiles: 5,
        doneFiles: 2,
        failedFiles: 0,
        totalBytes: 500,
        doneBytes: 200,
        speed: 10,
        phaseWeight: compressPhaseWeight,
        phaseFraction: 0.4,
      ),
    );
    await pumpPage(tester, _FakeRunController(state));

    expect(find.byKey(const Key('progress-transfer-speed')), findsNothing);
    expect(find.byKey(const Key('progress-transfer-size')), findsNothing);
    // 文件数仍然显示。
    expect(find.text('2/5 个文件'), findsOneWidget);
  });

  testWidgets('下载失败时给出人话提示而不是原始错误码', (tester) async {
    final state = RunViewState(
      label: 'Test-src',
      errorCode: 'remote.downloadFailed',
      progress: const RunProgress(
        phase: RunPhase.transfer,
        totalFiles: 2,
        doneFiles: 1,
        failedFiles: 1,
        totalBytes: 200,
        doneBytes: 100,
        speed: 0,
      ),
    );
    await pumpPage(tester, _FakeRunController(state));

    expect(find.text('部分文件下载失败，详见日志'), findsOneWidget);
  });

  testWidgets('点了取消立刻显示「正在取消…」，按钮不再可点', (tester) async {
    final state = RunViewState(
      label: 'Test-src',
      running: true,
      cancelling: true,
      progress: const RunProgress(
        phase: RunPhase.transfer,
        totalFiles: 3,
        doneFiles: 1,
        failedFiles: 0,
        totalBytes: 300,
        doneBytes: 100,
        speed: 20,
      ),
    );
    await pumpPage(tester, _FakeRunController(state));

    // 断连要一两秒才真正停下，这期间必须给反馈，否则看起来像「点了没反应」。
    expect(find.byKey(const Key('progress-cancelling')), findsOneWidget);
    expect(find.text('正在取消…'), findsOneWidget);
    expect(find.text('取消运行'), findsNothing);
  });

  testWidgets('取消结束后显示「已取消」而不是红色报错', (tester) async {
    final state = RunViewState(
      label: 'Test-src',
      errorCode: 'run.cancelled',
      progress: const RunProgress(
        phase: RunPhase.transfer,
        totalFiles: 3,
        doneFiles: 1,
        failedFiles: 0,
        totalBytes: 300,
        doneBytes: 100,
        speed: 0,
      ),
    );
    await pumpPage(tester, _FakeRunController(state));

    expect(find.byKey(const Key('progress-cancelled')), findsOneWidget);
    expect(find.text('已取消'), findsOneWidget);
    expect(find.text('错误：run.cancelled'), findsNothing);
  });

  testWidgets('compress queue lists artifacts with percent and status', (
    tester,
  ) async {
    final state = RunViewState(
      task: _task(),
      running: true,
      progress: const RunProgress(
        phase: RunPhase.compress,
        totalFiles: 5,
        doneFiles: 2,
        failedFiles: 0,
        totalBytes: 500,
        doneBytes: 200,
        speed: 10,
        phaseWeight: compressPhaseWeight,
        phaseFraction: 0.4,
      ),
      compressQueue: const [
        CompressQueueItem(
          name: 'Camera.zip',
          files: 3,
          bytes: 300,
          fraction: 0.42,
        ),
        CompressQueueItem(
          name: 'Docs.zip',
          files: 2,
          bytes: 200,
          fraction: 1,
          status: CompressQueueStatus.done,
        ),
        CompressQueueItem(
          name: 'Old.zip',
          files: 0,
          bytes: 0,
          fraction: 1,
          status: CompressQueueStatus.deleted,
        ),
      ],
    );
    await pumpPage(tester, _FakeRunController(state));

    expect(find.text('压缩队列'), findsOneWidget);
    expect(find.text('Camera.zip'), findsOneWidget);
    expect(find.text('42%'), findsOneWidget);
    expect(find.text('3 个文件'), findsOneWidget);
    expect(find.text('已上传'), findsOneWidget);
    expect(find.text('已清理'), findsOneWidget);
    // 阶段加权：压缩阶段最多推进到 35% 之后才进入传输。
    expect(find.byType(LinearProgressIndicator), findsWidgets);
  });

  testWidgets('finished run shows status badge and no cancel', (tester) async {
    final started = DateTime.utc(2026, 12, 1, 8);
    final state = RunViewState(
      task: _task(),
      record: RunRecord(
        id: 'run-1',
        taskId: 't1',
        status: RunStatus.success,
        phase: RunPhase.finalize,
        startedAt: started,
        finishedAt: started.add(const Duration(seconds: 65)),
        plannedFiles: 2,
        doneFiles: 2,
        doneBytes: 10,
      ),
      progress: const RunProgress(
        phase: RunPhase.finalize,
        totalFiles: 2,
        doneFiles: 2,
        failedFiles: 0,
        totalBytes: 10,
        doneBytes: 10,
        speed: 0,
      ),
    );
    await pumpPage(tester, _FakeRunController(state));

    expect(find.text('成功'), findsOneWidget);
    expect(find.text('取消运行'), findsNothing);
  });

  testWidgets('lists recent runs with task names', (tester) async {
    await TaskRepository(db).insert(_task());
    await RunRepository(db).save(
      RunRecord(
        id: 'run-old',
        taskId: 't1',
        status: RunStatus.success,
        phase: RunPhase.finalize,
        startedAt: DateTime.utc(2026, 12, 1, 8),
        finishedAt: DateTime.utc(2026, 12, 1, 8, 0, 30),
        plannedFiles: 3,
        doneFiles: 3,
        doneBytes: 300,
      ),
    );

    await pumpPage(tester, _FakeRunController(const RunViewState()));

    expect(find.text('照片备份'), findsOneWidget);
    expect(find.textContaining('3/3 个文件'), findsOneWidget);
  });

  testWidgets('tapping a recent run opens the detail sheet', (tester) async {
    await TaskRepository(db).insert(_task());
    final runs = RunRepository(db);
    await runs.save(
      RunRecord(
        id: 'run-fail',
        taskId: 't1',
        status: RunStatus.partial,
        phase: RunPhase.finalize,
        startedAt: DateTime.utc(2026, 12, 1, 8),
        finishedAt: DateTime.utc(2026, 12, 1, 8, 0, 30),
        plannedFiles: 2,
        doneFiles: 1,
        doneBytes: 10,
        error: const AppErrorSummary(
          code: 'webdav.timeout',
          message: '上传 a.txt 超时',
        ),
      ),
    );
    await runs.upsertItem(
      runId: 'run-fail',
      relPath: 'a.txt',
      action: 'add',
      status: 'failed',
      bytes: 2048,
      mtime: DateTime.utc(2026, 12, 1, 7).millisecondsSinceEpoch,
      errorCode: 'webdav.timeout',
    );
    await runs.upsertItem(
      runId: 'run-fail',
      relPath: 'b.txt',
      action: 'delete',
      status: 'ok',
    );

    await pumpPage(tester, _FakeRunController(const RunViewState()));
    await tester.tap(find.text('照片备份'));
    await tester.pumpAndSettle();

    expect(find.text('文件明细'), findsOneWidget);
    expect(find.text('失败原因'), findsOneWidget);
    expect(find.textContaining('webdav.timeout'), findsWidgets);
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.text('b.txt'), findsOneWidget);
    expect(find.textContaining('2.0 KB'), findsOneWidget);
  });

  testWidgets('运行详情显示总大小、平均网速与总耗时', (tester) async {
    await TaskRepository(db).insert(_task());
    final started = DateTime.utc(2026, 12, 1, 8);
    await RunRepository(db).save(
      RunRecord(
        id: 'run-meta',
        taskId: 't1',
        status: RunStatus.success,
        phase: RunPhase.finalize,
        startedAt: started,
        finishedAt: started.add(const Duration(seconds: 4)),
        plannedFiles: 2,
        plannedBytes: 4096,
        doneFiles: 2,
        doneBytes: 4096,
      ),
    );

    await pumpPage(tester, _FakeRunController(const RunViewState()));
    await tester.tap(find.text('照片备份'));
    await tester.pumpAndSettle();

    expect(find.textContaining('总大小 4.0 KB'), findsOneWidget);
    // 4096 B / 4s = 1.0 KB/s
    expect(find.textContaining('平均网速 1.0 KB/s'), findsOneWidget);
    expect(find.textContaining('耗时 00:04'), findsOneWidget);
  });

  testWidgets('empty history renders no text at all', (tester) async {
    await pumpPage(tester, _FakeRunController(const RunViewState()));

    // 没有进度时整页留白：连占位文案都不出现
    expect(find.text('还没有运行记录'), findsNothing);
  });

  testWidgets('清单写失败时进度页留一个补写入口', (tester) async {
    final fake = _FakeRunController(
      RunViewState(
        task: _task(),
        errorCode: manifestErrorCode,
        record: RunRecord(
          id: 'run-manifest',
          taskId: 't1',
          status: RunStatus.partial,
          phase: RunPhase.finalize,
          startedAt: DateTime.utc(2026, 12, 1),
        ),
      ),
    );

    await pumpPage(tester, fake);

    // 弹框里选了「稍后处理」的用户，回来还能补写。
    await tester.tap(find.byKey(const Key('progress-retry-manifest')));
    await tester.pumpAndSettle();

    expect(fake.manifestRetries, 1);
    // 成功不再弹底部提示：入口消失本身就是结果。
    expect(find.text('校验清单已补写完成'), findsNothing);
  });

  testWidgets('其它错误不显示补写入口', (tester) async {
    final fake = _FakeRunController(
      RunViewState(
        task: _task(),
        errorCode: 'webdav.timeout',
        record: RunRecord(
          id: 'run-timeout',
          taskId: 't1',
          status: RunStatus.partial,
          phase: RunPhase.finalize,
          startedAt: DateTime.utc(2026, 12, 1),
        ),
      ),
    );

    await pumpPage(tester, fake);

    expect(find.byKey(const Key('progress-retry-manifest')), findsNothing);
  });
}
