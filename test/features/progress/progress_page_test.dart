import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qbackup/domain/models/transfer_task.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/data/repos/task_repository.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/run/progress.dart';
import 'package:qbackup/features/progress/application/transfer_tasks_controller.dart';
import 'package:qbackup/features/progress/application/run_controller.dart';
import 'package:qbackup/features/progress/application/task_queue_controller.dart';
import 'package:qbackup/features/progress/presentation/progress_page.dart';
import 'package:qbackup/features/compress_tasks/application/compress_task_runner.dart';
import 'package:qbackup/features/tasks/application/task_run_result.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/l10n/generated/app_localizations.dart';

import '../../support/fake_task_queue.dart';
import '../../support/localization_delegates.dart';
import '../../support/memory_run_repository.dart';
import '../../support/tmp_config.dart';

class _FakeRunController extends RunController {
  _FakeRunController(this._initial);

  final RunViewState _initial;
  int cancelCalls = 0;
  int pauseCalls = 0;
  int resumeCalls = 0;
  int manifestRetries = 0;

  @override
  RunViewState build() => _initial;

  @override
  void cancel() => cancelCalls++;

  @override
  void pause() => pauseCalls++;

  @override
  Future<void> resume(Task task, RunRecord record, {String? password}) async {
    resumeCalls++;
  }

  @override
  Future<bool> retryManifest() async {
    manifestRetries++;
    return true;
  }
}

class _FakeTransferTasksController extends TransferTasksController {
  _FakeTransferTasksController(this._initial);

  final TransferTasksState _initial;
  final List<String> cancelled = [];
  final List<String> paused = [];
  final List<String> resumed = [];
  final List<Duration> intervals = [];
  int refreshCalls = 0;

  @override
  TransferTasksState build() => _initial;

  @override
  void cancel(String id) => cancelled.add(id);

  @override
  void pause(String id) => paused.add(id);

  @override
  Future<void> resume(String id) async => resumed.add(id);

  @override
  void setProgressPublishInterval(Duration value) => intervals.add(value);

  @override
  void refreshProgress() => refreshCalls++;
}

/// 压缩任务执行器的替身：只提供一份运行态，取消 / 暂停 / 继续各记一笔。
class _FakeCompressRunner extends CompressTaskRunner {
  _FakeCompressRunner(this._initial);

  final CompressTaskRunState _initial;
  int cancelCalls = 0;
  int pauseCalls = 0;
  int resumeCalls = 0;

  @override
  CompressTaskRunState build() => _initial;

  @override
  void cancel() => cancelCalls++;

  @override
  void pause() => pauseCalls++;

  @override
  Future<TaskRunResult?> resume({
    Future<String?> Function()? requestPassword,
  }) async {
    resumeCalls++;
    return null;
  }
}

Task _task({
  TransferMode mode = TransferMode.direct,
  String id = 't1',
  String name = '照片备份',
  SyncDirection direction = SyncDirection.localToRemoteSync,
}) => Task(
  id: id,
  name: name,
  direction: direction,
  mode: mode,
  local: const LocalRoot.path('/data'),
  remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
  createdAt: DateTime.utc(2026, 12, 1),
  updatedAt: DateTime.utc(2026, 12, 1),
);

void main() {
  late MemoryRunRepository history;

  setUp(() async {
    await resetTmpConfig();
    useMemoryConfig();
    history = MemoryRunRepository();
  });

  Future<void> pumpPage(
    WidgetTester tester,
    _FakeRunController fake, {
    _FakeTransferTasksController? transfers,
    _FakeCompressRunner? compressRunner,
    FakeTaskQueueController? queue,
  }) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configStoreProvider.overrideWithValue(tmpConfigStore()),
          runRepositoryProvider.overrideWithValue(history),
          runControllerProvider.overrideWith(() => fake),
          compressTaskRunnerProvider.overrideWith(
            () =>
                compressRunner ??
                _FakeCompressRunner(const CompressTaskRunState()),
          ),
          transferTasksProvider.overrideWith(
            () =>
                transfers ??
                _FakeTransferTasksController(
                  const TransferTasksState(loaded: true),
                ),
          ),
          taskQueueProvider.overrideWith(
            () => queue ?? FakeTaskQueueController(),
          ),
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

  testWidgets('进度页固定 5 秒刷新一次进度', (tester) async {
    final transfers = _FakeTransferTasksController(
      const TransferTasksState(loaded: true),
    );
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      transfers: transfers,
    );

    // 打开页面先补刷一次；之后固定 5 秒一次，与网速的平滑窗口一致。
    expect(transfers.intervals.last, const Duration(seconds: 5));
    expect(transfers.refreshCalls, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(transfers.refreshCalls, 1);
    await tester.pump(const Duration(seconds: 4));
    expect(transfers.refreshCalls, 2);
    await tester.pump(const Duration(seconds: 5));
    expect(transfers.refreshCalls, 3);
  });

  testWidgets('running view shows phase, progress and cancel action', (
    tester,
  ) async {
    final controllerState = RunViewState(
      // 日志只给压缩看，所以这里用压缩任务。
      task: _task(mode: TransferMode.compress),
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
    final queue = FakeTaskQueueController();
    await pumpPage(tester, fake, queue: queue);

    expect(find.text('照片备份 · 传输'), findsOneWidget);
    expect(find.text('2/4 个文件'), findsOneWidget);
    expect(find.text('取消运行'), findsOneWidget);

    // 网络传输四项：已完成/总大小、百分比、5 秒平均网速、剩余时间。
    expect(find.text('100 B / 200 B'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('网速：50 B/s'), findsOneWidget);
    expect(find.text('剩余：00:02'), findsOneWidget);

    await tester.tap(find.text('日志'));
    await tester.pumpAndSettle();
    expect(find.text('完成：a.txt'), findsOneWidget);
    expect(find.text('失败：b.txt'), findsOneWidget);

    await tester.tap(find.text('取消运行'));
    expect(queue.cancelCalls, 1);
  });

  testWidgets('同步任务不摆日志下拉框', (tester) async {
    final fake = _FakeRunController(
      RunViewState(
        task: _task(),
        running: true,
        progress: const RunProgress(
          phase: RunPhase.transfer,
          totalFiles: 2,
          doneFiles: 1,
          failedFiles: 0,
          totalBytes: 20,
          doneBytes: 10,
          speed: 0,
        ),
        log: const [
          RunLogEvent.phase(RunPhase.scan),
          RunLogEvent.file('a.txt', true),
        ],
      ),
    );
    await pumpPage(tester, fake);

    expect(find.text('照片备份 · 传输'), findsOneWidget);
    expect(find.text('日志'), findsNothing);
  });

  testWidgets('压缩任务在进度页显示整条任务的总进度', (tester) async {
    final runner = _FakeCompressRunner(
      CompressTaskRunState(
        task: _task(id: 'c1', name: '压缩任务', mode: TransferMode.compress),
        taskName: '压缩任务',
        running: true,
        phase: CompressRunPhase.executing,
        progress: 0.4,
        done: 2,
        total: 5,
        doneBytes: 2048,
      ),
    );
    final queue = FakeTaskQueueController();
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      compressRunner: runner,
      queue: queue,
    );

    // 标题 = 任务名 · 阶段；下面是整条任务的百分比、已处理项数与已产出字节。
    expect(find.text('压缩任务 · 压缩'), findsOneWidget);
    expect(find.text('40%'), findsOneWidget);
    expect(find.text('2/5 项'), findsOneWidget);
    expect(find.text('2.0 KB'), findsOneWidget);
    expect(find.byKey(const Key('progress-compress-bar')), findsOneWidget);

    await tester.tap(find.byKey(const Key('progress-compress-cancel')));
    expect(queue.cancelCalls, 1);
  });

  testWidgets('压缩任务比对阶段报「扫描」，进度按已比对项走', (tester) async {
    final runner = _FakeCompressRunner(
      CompressTaskRunState(
        task: _task(id: 'c1', name: '压缩任务', mode: TransferMode.compress),
        taskName: '压缩任务',
        running: true,
        progress: 0.5,
        done: 1,
        total: 2,
      ),
    );
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      compressRunner: runner,
    );

    expect(find.text('压缩任务 · 扫描'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('1/2 项'), findsOneWidget);
  });

  testWidgets('下载任务单独成行：进度、状态与时间，且没有日志下拉框', (tester) async {
    final started = DateTime.utc(2026, 12, 6, 2, 30);
    final transfers = _FakeTransferTasksController(
      TransferTasksState(
        tasks: [
          TransferTask(
            id: 'dl-run',
            label: 'Test-src',
            status: TransferTaskStatus.running,
            startedAt: started,
            totalFiles: 3,
            totalBytes: 300,
          ),
        ],
        progress: const {
          'dl-run': RunProgress(
            phase: RunPhase.transfer,
            totalFiles: 3,
            doneFiles: 1,
            failedFiles: 0,
            totalBytes: 300,
            doneBytes: 100,
            speed: 20,
          ),
        },
        loaded: true,
      ),
    );
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      transfers: transfers,
    );

    // 不再有「下载任务」分组标题，左侧统一挂「下载」类型标签。
    expect(find.text('下载任务'), findsNothing);
    expect(find.text('下载'), findsOneWidget);
    expect(find.text('Test-src'), findsOneWidget);
    // 右上方是执行结果，下一行是日期和时间。
    expect(find.byKey(const Key('transfer-status-dl-run')), findsOneWidget);
    expect(find.text('下载中'), findsOneWidget);
    expect(
      find.text(DateFormat('yyyy-MM-dd HH:mm').format(started.toLocal())),
      findsOneWidget,
    );
    // 明细：文件数、大小、网速、剩余时间。
    expect(find.textContaining('1/3 个文件'), findsOneWidget);
    expect(find.textContaining('100 B / 300 B'), findsOneWidget);
    expect(find.textContaining('网速：20 B/s'), findsOneWidget);
    expect(find.textContaining('剩余：00:10'), findsOneWidget);

    // 下载没有日志下拉框。
    expect(find.text('日志'), findsNothing);
    expect(find.byType(ExpansionTile), findsNothing);

    await tester.tap(find.byKey(const Key('transfer-cancel-dl-run')));
    expect(transfers.cancelled, ['dl-run']);
  });

  testWidgets('上传任务同样成行：类型标签写「上传」、状态写「上传中」', (tester) async {
    final started = DateTime.utc(2026, 12, 6, 3, 5);
    final transfers = _FakeTransferTasksController(
      TransferTasksState(
        tasks: [
          TransferTask(
            id: 'up-run',
            label: 'report.pdf',
            kind: TransferTaskKind.upload,
            targetDir: 'backup',
            status: TransferTaskStatus.running,
            startedAt: started,
            totalFiles: 2,
            totalBytes: 200,
          ),
        ],
        progress: const {
          'up-run': RunProgress(
            phase: RunPhase.transfer,
            totalFiles: 2,
            doneFiles: 1,
            failedFiles: 0,
            totalBytes: 200,
            doneBytes: 50,
            speed: 10,
          ),
        },
        loaded: true,
      ),
    );
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      transfers: transfers,
    );

    // 左侧是「上传」标签，右上方是「上传中」——不能写成「下载中」。
    expect(find.text('上传'), findsOneWidget);
    expect(find.text('上传中'), findsOneWidget);
    expect(find.text('下载中'), findsNothing);
    expect(find.text('report.pdf'), findsOneWidget);
    expect(find.byKey(const Key('transfer-status-up-run')), findsOneWidget);
    // 明细与下载同款：文件数、大小、网速。
    expect(find.textContaining('1/2 个文件'), findsOneWidget);
    expect(find.textContaining('50 B / 200 B'), findsOneWidget);

    await tester.tap(find.byKey(const Key('transfer-cancel-up-run')));
    expect(transfers.cancelled, ['up-run']);
  });

  testWidgets('上传任务点开是文件列表：大小、上传中百分比、已上传绿标签', (tester) async {
    // 三个文件：a 传完、b 正在传（200 字节里传了 100）、c 还没开始。
    final view =
        TransferFileProgress(const [
            TransferPlanItem(
              local: '/src/a.txt',
              remote: 'backup/dir/a.txt',
              size: 100,
            ),
            TransferPlanItem(
              local: '/src/b.txt',
              remote: 'backup/dir/b.txt',
              size: 200,
            ),
            TransferPlanItem(
              local: '/src/c.txt',
              remote: 'backup/dir/c.txt',
              size: 300,
            ),
          ])
          ..done.add('backup/dir/a.txt')
          ..inFlight['backup/dir/b.txt'] = 100;
    final transfers = _FakeTransferTasksController(
      TransferTasksState(
        tasks: [
          TransferTask(
            id: 'up-folder',
            label: '3 个文件',
            kind: TransferTaskKind.upload,
            targetDir: 'backup',
            status: TransferTaskStatus.running,
            startedAt: DateTime.utc(2026, 12, 10, 9),
            totalFiles: 3,
            totalBytes: 600,
          ),
        ],
        files: {'up-folder': view},
        loaded: true,
      ),
    );
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      transfers: transfers,
    );

    await tester.tap(find.text('3 个文件'));
    await tester.pumpAndSettle();

    // 树按「相对目标目录」的远端路径搭：目录 dir 下面三个文件，各带大小。
    expect(find.text('dir'), findsOneWidget);
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.text('100 B'), findsOneWidget);
    expect(find.text('200 B'), findsOneWidget);
    // 三种状态各自的标签。
    expect(find.text('已上传'), findsOneWidget);
    expect(find.text('上传中 50%'), findsOneWidget);
    expect(find.text('未上传'), findsOneWidget);
  });

  testWidgets('下载任务点开也是文件列表：状态写「下载中 / 已下载」', (tester) async {
    final view =
        TransferFileProgress(const [
            TransferPlanItem(
              local: '/dst/dir/a.txt',
              remote: 'src/dir/a.txt',
              size: 100,
            ),
            TransferPlanItem(
              local: '/dst/dir/b.txt',
              remote: 'src/dir/b.txt',
              size: 200,
            ),
          ])
          ..done.add('src/dir/a.txt')
          ..inFlight['src/dir/b.txt'] = 50;
    final transfers = _FakeTransferTasksController(
      TransferTasksState(
        tasks: [
          TransferTask(
            id: 'dl-folder',
            label: '2 个文件',
            targetDir: '/dst',
            status: TransferTaskStatus.running,
            startedAt: DateTime.utc(2026, 12, 10, 9),
            totalFiles: 2,
            totalBytes: 300,
          ),
        ],
        files: {'dl-folder': view},
        loaded: true,
      ),
    );
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      transfers: transfers,
    );

    await tester.tap(find.text('2 个文件'));
    await tester.pumpAndSettle();

    // 下载树用的是本地路径：目标目录下的 dir 里两个文件。
    expect(find.text('dir'), findsOneWidget);
    expect(find.text('a.txt'), findsOneWidget);
    expect(find.text('已下载'), findsOneWidget);
    expect(find.text('下载中 25%'), findsOneWidget);
  });

  testWidgets('下载与运行历史按时间混排，不再置顶', (tester) async {
    await TaskRepository(tmpTasks()).insert(_task());
    await history.save(
      RunRecord(
        id: 'run-early',
        taskId: 't1',
        status: RunStatus.success,
        phase: RunPhase.finalize,
        startedAt: DateTime.utc(2026, 12, 7, 12, 10),
        finishedAt: DateTime.utc(2026, 12, 7, 12, 16),
      ),
    );
    final transfers = _FakeTransferTasksController(
      TransferTasksState(
        tasks: [
          TransferTask(
            id: 'dl-late',
            label: '新下载',
            status: TransferTaskStatus.cancelled,
            startedAt: DateTime.utc(2026, 12, 7, 14, 18),
            finishedAt: DateTime.utc(2026, 12, 7, 14, 19),
          ),
        ],
        loaded: true,
      ),
    );

    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      transfers: transfers,
    );

    final downloadTop = tester
        .getTopLeft(find.byKey(const Key('transfer-status-dl-late')))
        .dy;
    final historyTop = tester
        .getTopLeft(find.byKey(const Key('run-status-run-early')))
        .dy;
    // 14:19 的下载排在 12:16 的历史前面，而不是固定置顶/置底。
    expect(downloadTop, lessThan(historyTop));
  });

  testWidgets('下载下完：状态写「成功」，时间用结束时间', (tester) async {
    final started = DateTime.utc(2026, 12, 6, 2, 30);
    final finished = started.add(const Duration(minutes: 2));
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      transfers: _FakeTransferTasksController(
        TransferTasksState(
          tasks: [
            TransferTask(
              id: 'dl-done',
              label: 'Photos',
              status: TransferTaskStatus.success,
              startedAt: started,
              finishedAt: finished,
              totalFiles: 2,
              doneFiles: 2,
              totalBytes: 2048,
              doneBytes: 2048,
            ),
          ],
          loaded: true,
        ),
      ),
    );

    expect(find.text('成功'), findsOneWidget);
    expect(find.textContaining('2/2 个文件'), findsOneWidget);
    expect(
      find.text(DateFormat('yyyy-MM-dd HH:mm').format(finished.toLocal())),
      findsOneWidget,
    );
    expect(find.byKey(const Key('transfer-cancel-dl-done')), findsNothing);
  });

  testWidgets('下载失败：状态写「失败」并带上失败文件数', (tester) async {
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      transfers: _FakeTransferTasksController(
        TransferTasksState(
          tasks: [
            TransferTask(
              id: 'dl-fail',
              label: 'Test-src',
              status: TransferTaskStatus.failed,
              startedAt: DateTime.utc(2026, 12, 6, 2, 30),
              finishedAt: DateTime.utc(2026, 12, 6, 2, 31),
              totalFiles: 2,
              doneFiles: 0,
              failedFiles: 2,
              totalBytes: 200,
              doneBytes: 0,
              errorCode: 'remote.downloadFailed',
            ),
          ],
          loaded: true,
        ),
      ),
    );

    expect(find.text('失败'), findsOneWidget);
    expect(find.textContaining('2 个文件失败'), findsOneWidget);
    expect(find.textContaining('remote.downloadFailed'), findsOneWidget);
  });

  testWidgets('速度未知时剩余时间给出占位而不是空着', (tester) async {
    final state = RunViewState(
      task: _task(),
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

    expect(find.text('剩余：-:-'), findsOneWidget);
    // 网速取不到时也保留这一段，只把数值换成「-」。
    expect(find.text('网速：-'), findsOneWidget);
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

  testWidgets('运行中点「暂停」：按钮就摆在取消旁边，点了就走暂停', (tester) async {
    final state = RunViewState(
      task: _task(),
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
    );
    final fake = _FakeRunController(state);
    final queue = FakeTaskQueueController();
    await pumpPage(tester, fake, queue: queue);

    // 暂停和取消并排：两个都是「停」，但暂停能接着跑。
    expect(find.byKey(const Key('progress-pause')), findsOneWidget);
    expect(find.byKey(const Key('progress-cancel')), findsOneWidget);

    await tester.tap(find.byKey(const Key('progress-pause')));
    expect(queue.pauseCalls, 1);
    expect(queue.cancelCalls, 0);
  });

  testWidgets('暂停进行中显示「正在暂停…」，不再给暂停按钮', (tester) async {
    final state = RunViewState(
      task: _task(),
      running: true,
      pausing: true,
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

    // 断连要一两秒：这期间换成提示文字，避免看起来像「点了没反应」。
    expect(find.byKey(const Key('progress-pausing')), findsOneWidget);
    expect(find.text('正在暂停…'), findsOneWidget);
    expect(find.byKey(const Key('progress-pause')), findsNothing);
    expect(find.byKey(const Key('progress-cancel')), findsNothing);
  });

  testWidgets('暂停结束后顶部卡片给「继续」，点它接着跑', (tester) async {
    final started = DateTime.utc(2026, 12, 8, 10);
    final state = RunViewState(
      task: _task(),
      record: RunRecord(
        id: 'run-paused',
        taskId: 't1',
        status: RunStatus.paused,
        phase: RunPhase.transfer,
        startedAt: started,
        plannedFiles: 3,
        doneFiles: 1,
      ),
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
    final fake = _FakeRunController(state);
    final queue = FakeTaskQueueController();
    await pumpPage(tester, fake, queue: queue);

    // 暂停的运行不写错误码：卡片上不能出现红色报错，也不该有「取消运行」。
    expect(find.byKey(const Key('progress-resume')), findsOneWidget);
    expect(find.text('继续'), findsOneWidget);
    expect(find.byKey(const Key('progress-cancel')), findsNothing);
    expect(find.textContaining('错误：'), findsNothing);

    await tester.tap(find.byKey(const Key('progress-resume')));
    await tester.pumpAndSettle();
    expect(queue.resumeCalls, 1);

    // 暂停占住队列：还能直接丢掉这一项，让后面的任务接着跑。
    await tester.tap(find.byKey(const Key('progress-discard')));
    await tester.pumpAndSettle();
    expect(queue.cancelCalls, 1);
  });

  testWidgets('压缩任务跑着能点「暂停」，点了就走暂停而不是取消', (tester) async {
    final running = _FakeCompressRunner(
      CompressTaskRunState(
        task: _task(id: 'c1', name: '压缩任务', mode: TransferMode.compress),
        taskName: '压缩任务',
        running: true,
        phase: CompressRunPhase.executing,
        progress: 0.4,
        done: 2,
        total: 5,
      ),
    );
    final queue = FakeTaskQueueController();
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      compressRunner: running,
      queue: queue,
    );

    await tester.tap(find.byKey(const Key('progress-compress-pause')));
    expect(queue.pauseCalls, 1);
    expect(queue.cancelCalls, 0);
  });

  testWidgets('压缩任务暂停后卡片留着：进度停住，给「继续」与「取消」', (tester) async {
    final paused = _FakeCompressRunner(
      CompressTaskRunState(
        task: _task(id: 'c1', name: '压缩任务', mode: TransferMode.compress),
        taskName: '压缩任务',
        paused: true,
        phase: CompressRunPhase.executing,
        progress: 0.4,
        done: 2,
        total: 5,
      ),
    );
    final queue = FakeTaskQueueController();
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      compressRunner: paused,
      queue: queue,
    );

    // 卡片不能消失（「继续」就在这张卡上），进度条与计数停在暂停那一刻。
    expect(find.byKey(const Key('progress-compress-bar')), findsOneWidget);
    expect(find.text('2/5 项'), findsOneWidget);
    expect(find.byKey(const Key('progress-compress-pause')), findsNothing);
    expect(find.byKey(const Key('progress-compress-cancel')), findsNothing);

    await tester.tap(find.byKey(const Key('progress-compress-resume')));
    await tester.pumpAndSettle();
    expect(queue.resumeCalls, 1);

    await tester.tap(find.byKey(const Key('progress-compress-discard')));
    await tester.pumpAndSettle();
    expect(queue.cancelCalls, 1);
  });

  testWidgets('传输任务暂停后给「继续」，进度停在原处', (tester) async {
    final started = DateTime.utc(2026, 12, 8, 11);
    final transfers = _FakeTransferTasksController(
      TransferTasksState(
        tasks: [
          TransferTask(
            id: 'dl-paused',
            label: 'Photos',
            status: TransferTaskStatus.paused,
            startedAt: started,
            totalFiles: 4,
            doneFiles: 1,
            totalBytes: 400,
            doneBytes: 100,
            plan: const [
              TransferPlanItem(
                local: 'C:/dl/Photos/b.txt',
                remote: 'src/b.txt',
                size: 100,
              ),
            ],
          ),
        ],
        loaded: true,
      ),
    );
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      transfers: transfers,
    );

    expect(find.text('已暂停'), findsOneWidget);
    // 暂停不是结束：卡片仍在，但「继续」之外也要能直接丢弃这条记录，
    // 否则用户只能先继续跑起来再取消。
    expect(find.byKey(const Key('transfer-resume-dl-paused')), findsOneWidget);
    expect(find.byKey(const Key('transfer-cancel-dl-paused')), findsOneWidget);
    expect(find.textContaining('1/4 个文件'), findsOneWidget);

    await tester.tap(find.byKey(const Key('transfer-resume-dl-paused')));
    await tester.pumpAndSettle();
    expect(transfers.resumed, ['dl-paused']);

    await tester.tap(find.byKey(const Key('transfer-cancel-dl-paused')));
    await tester.pumpAndSettle();
    expect(transfers.cancelled, ['dl-paused']);
  });

  testWidgets('服务器不支持分块时，暂停的上传行提示继续会从头重传', (tester) async {
    final started = DateTime.utc(2026, 12, 8, 11);
    final transfers = _FakeTransferTasksController(
      TransferTasksState(
        tasks: [
          TransferTask(
            id: 'up-restart',
            label: 'big.7z',
            kind: TransferTaskKind.upload,
            status: TransferTaskStatus.paused,
            startedAt: started,
            totalFiles: 1,
            totalBytes: 200,
            doneBytes: 80,
            resumeFromStart: true,
            plan: const [
              TransferPlanItem(
                local: 'C:/src/big.7z',
                remote: 'backup/big.7z',
                size: 200,
              ),
            ],
          ),
        ],
        loaded: true,
      ),
    );
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      transfers: transfers,
    );

    expect(
      find.byKey(const Key('transfer-resume-hint-up-restart')),
      findsOneWidget,
    );
    expect(find.textContaining('继续时当前文件会从头上传'), findsOneWidget);
  });

  testWidgets('压缩任务暂停收尾显示「正在暂停…」，不是「正在取消…」', (tester) async {
    final pausing = _FakeCompressRunner(
      CompressTaskRunState(
        task: _task(id: 'c1', name: '压缩任务', mode: TransferMode.compress),
        taskName: '压缩任务',
        running: true,
        pausing: true,
        phase: CompressRunPhase.executing,
        progress: 0.4,
        done: 2,
        total: 5,
      ),
    );
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      compressRunner: pausing,
    );

    expect(find.byKey(const Key('progress-compress-pausing')), findsOneWidget);
    expect(find.text('正在暂停…'), findsOneWidget);
    // 暂停也会让令牌 isCancelled 变真，但界面不能据此说成「正在取消」。
    expect(find.byKey(const Key('progress-compress-cancelling')), findsNothing);
    expect(find.text('正在取消…'), findsNothing);
  });

  testWidgets('等待执行的任务列在队首下方，并能逐条取消', (tester) async {
    final queue = FakeTaskQueueController(
      initial: const TaskQueueState(
        items: [
          TaskQueueItem(
            id: 'q0',
            taskId: 't1',
            taskName: '照片备份',
            mode: TransferMode.direct,
            direction: SyncDirection.localToRemoteSync,
            status: TaskQueueStatus.running,
          ),
          TaskQueueItem(
            id: 'q1',
            taskId: 'c1',
            taskName: '压缩任务',
            mode: TransferMode.compress,
            direction: SyncDirection.localToRemoteCopy,
          ),
          TaskQueueItem(
            id: 'q2',
            taskId: 't2',
            taskName: '文档同步',
            mode: TransferMode.direct,
            direction: SyncDirection.remoteToLocalSync,
          ),
        ],
      ),
    );
    final running = RunViewState(
      task: _task(),
      running: true,
      progress: const RunProgress(
        phase: RunPhase.transfer,
        totalFiles: 2,
        doneFiles: 1,
        failedFiles: 0,
        totalBytes: 200,
        doneBytes: 100,
        speed: 0,
      ),
    );
    await pumpPage(tester, _FakeRunController(running), queue: queue);

    expect(find.text('任务队列'), findsOneWidget);
    expect(find.text('等待执行'), findsNWidgets(2));
    expect(find.byKey(const Key('queue-waiting-q1')), findsOneWidget);
    expect(find.byKey(const Key('queue-waiting-q2')), findsOneWidget);
    // 等待区里压缩任务排在同步任务前面（下面的任务更晚执行）。
    expect(
      tester.getTopLeft(find.text('压缩任务')).dy,
      lessThan(tester.getTopLeft(find.text('文档同步')).dy),
    );

    await tester.tap(find.byKey(const Key('queue-cancel-q1')));
    await tester.pumpAndSettle();
    expect(queue.waitingCancelled, ['q1']);
  });

  testWidgets('只有排队任务时进度页也不留白', (tester) async {
    final queue = FakeTaskQueueController(
      initial: const TaskQueueState(
        items: [
          TaskQueueItem(
            id: 'q0',
            taskId: 't1',
            taskName: '照片备份',
            mode: TransferMode.direct,
            direction: SyncDirection.localToRemoteSync,
          ),
        ],
      ),
    );
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      queue: queue,
    );

    expect(find.text('任务队列'), findsOneWidget);
    expect(find.text('照片备份'), findsOneWidget);
    expect(find.text('等待执行'), findsOneWidget);
  });

  testWidgets('传输任务在跑时能点「暂停」，点了就走暂停而不是取消', (tester) async {
    final transfers = _FakeTransferTasksController(
      TransferTasksState(
        tasks: [
          TransferTask(
            id: 'up-run',
            label: 'report.pdf',
            kind: TransferTaskKind.upload,
            targetDir: 'backup',
            status: TransferTaskStatus.running,
            startedAt: DateTime.utc(2026, 12, 8, 12),
            totalFiles: 2,
            totalBytes: 200,
          ),
        ],
        loaded: true,
      ),
    );
    await pumpPage(
      tester,
      _FakeRunController(const RunViewState()),
      transfers: transfers,
    );

    await tester.tap(find.byKey(const Key('transfer-pause-up-run')));
    expect(transfers.paused, ['up-run']);
    expect(transfers.cancelled, isEmpty);
  });

  testWidgets('点了取消立刻显示「正在取消…」，按钮不再可点', (tester) async {
    final state = RunViewState(
      task: _task(),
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
      task: _task(),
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

  testWidgets('历史行左侧显示任务类型标签，不再显示绿色对勾', (tester) async {
    final tasks = [
      _task(id: 'compress', name: '压缩任务', mode: TransferMode.compress),
      _task(
        id: 'sync',
        name: '同步任务',
        direction: SyncDirection.localToRemoteSync,
      ),
      _task(
        id: 'upload',
        name: '上传任务',
        direction: SyncDirection.localToRemoteCopy,
      ),
      _task(
        id: 'download',
        name: '下载任务',
        direction: SyncDirection.remoteToLocalCopy,
      ),
    ];
    for (final task in tasks) {
      await TaskRepository(tmpTasks()).insert(task);
      await history.save(
        RunRecord(
          id: 'run-${task.id}',
          taskId: task.id,
          status: RunStatus.success,
          phase: RunPhase.finalize,
          startedAt: DateTime.utc(2026, 12, 7, 12),
          finishedAt: DateTime.utc(2026, 12, 7, 12, 0, 10),
          plannedFiles: 1,
          doneFiles: 1,
        ),
      );
    }

    await pumpPage(tester, _FakeRunController(const RunViewState()));

    for (final label in ['压缩', '同步', '上传', '下载']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // 执行结果仍然在右侧那一行显示，左侧不再重复一个绿色对勾。
    expect(find.byIcon(Icons.check_circle_outline), findsNothing);
  });

  testWidgets('lists recent runs with task names', (tester) async {
    await TaskRepository(tmpTasks()).insert(_task());
    await history.save(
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
    // 右侧两行：执行结果在上，日期时间在下。
    expect(find.byKey(const Key('run-status-run-old')), findsOneWidget);
    expect(find.text('成功'), findsOneWidget);
    expect(find.byKey(const Key('run-time-run-old')), findsOneWidget);
  });

  testWidgets('tapping a recent run opens the detail sheet', (tester) async {
    await TaskRepository(tmpTasks()).insert(_task());
    await history.save(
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
    await history.upsertItem(
      runId: 'run-fail',
      relPath: 'a.txt',
      action: 'add',
      status: 'failed',
      bytes: 2048,
      mtime: DateTime.utc(2026, 12, 1, 7).millisecondsSinceEpoch,
      errorCode: 'webdav.timeout',
    );
    await history.upsertItem(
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

  testWidgets('压缩历史按压缩包计数，点开只列压缩包的增删改', (tester) async {
    await TaskRepository(tmpTasks()).insert(_task(mode: TransferMode.compress));
    final started = DateTime.utc(2026, 12, 7, 9);
    await history.save(
      RunRecord(
        id: 'run-zip',
        taskId: 't1',
        status: RunStatus.success,
        phase: RunPhase.finalize,
        startedAt: started,
        finishedAt: started.add(const Duration(minutes: 1)),
        plannedFiles: 3,
        doneFiles: 3,
        doneBytes: 4096,
        deletedFiles: 1,
      ),
    );
    await history.upsertItem(
      runId: 'run-zip',
      relPath: 'Docs.zip',
      action: 'modify',
      status: 'ok',
      bytes: 2048,
    );
    await history.upsertItem(
      runId: 'run-zip',
      relPath: 'New.zip',
      action: 'add',
      status: 'ok',
      bytes: 2048,
    );
    await history.upsertItem(
      runId: 'run-zip',
      relPath: 'Old.zip',
      action: 'delete',
      status: 'ok',
    );

    await pumpPage(tester, _FakeRunController(const RunViewState()));

    // 历史行按「压缩包」计数，不能写成「个文件」。
    expect(find.textContaining('3/3 个压缩包'), findsOneWidget);
    expect(find.textContaining('个文件'), findsNothing);

    await tester.tap(find.text('照片备份'));
    await tester.pumpAndSettle();

    expect(find.text('压缩包变动'), findsOneWidget);
    expect(find.text('3 个压缩包'), findsOneWidget);
    expect(find.text('Docs.zip'), findsOneWidget);
    expect(find.text('New.zip'), findsOneWidget);
    expect(find.text('Old.zip'), findsOneWidget);
    // 增 / 改 / 删三态都在明细里。
    expect(find.textContaining('修改'), findsOneWidget);
    expect(find.textContaining('新增'), findsOneWidget);
    // 删除项没有大小/时间，整行就是「删除」两个字（上面的汇总行是长句子，
    // 不会和它撞）。
    expect(find.text('删除'), findsOneWidget);
  });

  testWidgets('运行明细按目录收成文件树，可折叠', (tester) async {
    await TaskRepository(tmpTasks()).insert(_task());
    final started = DateTime.utc(2026, 12, 7, 12, 16);
    await history.save(
      RunRecord(
        id: 'run-tree',
        taskId: 't1',
        status: RunStatus.success,
        phase: RunPhase.finalize,
        startedAt: started,
        finishedAt: started,
        plannedFiles: 2,
        doneFiles: 2,
      ),
    );
    await history.upsertItem(
      runId: 'run-tree',
      relPath: 'src/data/a.bin',
      action: 'add',
      status: 'ok',
      bytes: 2048,
    );
    await history.upsertItem(
      runId: 'run-tree',
      relPath: 'src/data/b.bin',
      action: 'modify',
      status: 'ok',
      bytes: 1024,
    );

    await pumpPage(tester, _FakeRunController(const RunViewState()));
    await tester.tap(find.text('照片备份'));
    await tester.pumpAndSettle();

    // 目录成行、文件只显示最后一段名字（不再是整串路径）。
    expect(find.text('src'), findsOneWidget);
    expect(find.text('data'), findsOneWidget);
    expect(find.text('a.bin'), findsOneWidget);
    expect(find.text('b.bin'), findsOneWidget);
    expect(find.text('src/data/a.bin'), findsNothing);

    // 点目录收起这一支，文件行跟着消失。
    await tester.tap(find.text('data'));
    await tester.pumpAndSettle();
    expect(find.text('a.bin'), findsNothing);
    expect(find.text('b.bin'), findsNothing);
    expect(find.text('src'), findsOneWidget);
  });

  testWidgets('运行详情显示总大小、平均网速与总耗时', (tester) async {
    await TaskRepository(tmpTasks()).insert(_task());
    final started = DateTime.utc(2026, 12, 1, 8);
    await history.save(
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

  testWidgets('成功后不再重复顶一张 100% 的进度卡片，只在历史里留一条', (tester) async {
    await TaskRepository(tmpTasks()).insert(_task());
    final started = DateTime.utc(2026, 12, 7, 12, 16);
    final record = RunRecord(
      id: 'run-done',
      taskId: 't1',
      status: RunStatus.success,
      phase: RunPhase.finalize,
      startedAt: started,
      finishedAt: started,
      plannedFiles: 14,
      doneFiles: 14,
      doneBytes: 768000,
    );
    await history.save(record);

    await pumpPage(
      tester,
      _FakeRunController(
        RunViewState(
          task: _task(),
          record: record,
          progress: const RunProgress(
            phase: RunPhase.finalize,
            totalFiles: 14,
            doneFiles: 14,
            failedFiles: 0,
            totalBytes: 750,
            doneBytes: 750,
            speed: 0,
          ),
        ),
      ),
    );

    // 顶部那张「照片备份 · 收尾 + 100%」的卡片撤掉：历史里已经有一条一样的，
    // 上下两处重复没有意义。
    expect(find.textContaining('· 收尾'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('照片备份'), findsOneWidget);
    expect(find.byKey(const Key('run-status-run-done')), findsOneWidget);
  });

  testWidgets('清单写失败时进度页留一个补写入口', (tester) async {
    await TaskRepository(tmpTasks()).insert(_task());
    final record = RunRecord(
      id: 'run-manifest',
      taskId: 't1',
      status: RunStatus.partial,
      phase: RunPhase.finalize,
      startedAt: DateTime.utc(2026, 12, 1),
    );
    // 历史里也有这条：失败/部分完成不参与「去重」，卡片必须留着，否则
    // 「补写清单」这个入口就没地方点了。
    await history.save(record);
    final fake = _FakeRunController(
      RunViewState(task: _task(), errorCode: manifestErrorCode, record: record),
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
