import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/features/progress/application/task_queue_controller.dart';
import 'package:qbackup/features/tasks/application/task_run_result.dart';

Task _task(String id, {TransferMode mode = TransferMode.direct}) => Task(
  id: id,
  name: id,
  direction: mode == TransferMode.compress
      ? SyncDirection.localToRemoteCopy
      : SyncDirection.localToRemoteSync,
  mode: mode,
  local: const LocalRoot.path('/data'),
  remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, 1),
);

/// 队列执行器的替身：按用例安排结论、用闸门卡住某一条，观察单并发与顺序。
class _FakeExecutor implements TaskQueueExecutor {
  final List<String> executed = [];
  final List<String> resumed = [];
  final List<String> paused = [];
  final List<String> cancelled = [];
  final List<String> abandoned = [];

  /// 每条任务的结论；没安排的一律成功。
  final Map<String, TaskRunResult> results = {};

  /// 给某条任务装一道闸门：execute 会停在这里，直到测试放行。
  final Map<String, Completer<void>> gates = {};

  /// 下一条 execute / resume 故意抛的错（只抛一次）。
  Object? executeError;
  Object? resumeError;

  /// 给 abandonPaused 装闸门，观察取消暂停项的异步清理窗口。
  Completer<void>? abandonGate;

  @override
  Future<TaskRunResult?> execute(TaskQueueItem item) async {
    executed.add(item.taskId);
    final error = executeError;
    if (error != null) {
      executeError = null;
      throw error;
    }
    final gate = gates.remove(item.taskId);
    if (gate != null) await gate.future;
    return results[item.taskId] ??
        const TaskRunResult(outcome: TaskRunOutcome.success);
  }

  @override
  Future<TaskRunResult?> resume(TaskQueueItem item) async {
    resumed.add(item.taskId);
    final error = resumeError;
    if (error != null) {
      resumeError = null;
      throw error;
    }
    return results[item.taskId] ??
        const TaskRunResult(outcome: TaskRunOutcome.success);
  }

  @override
  void pause(TaskQueueItem item) => paused.add(item.taskId);

  @override
  void cancel(TaskQueueItem item) => cancelled.add(item.taskId);

  @override
  Future<void> abandonPaused(TaskQueueItem item) async {
    abandoned.add(item.taskId);
    final gate = abandonGate;
    if (gate != null) await gate.future;
  }
}

void main() {
  late _FakeExecutor executor;
  late ProviderContainer container;

  TaskQueueController queue() => container.read(taskQueueProvider.notifier);
  TaskQueueState snapshot() => container.read(taskQueueProvider);

  /// 让已入队的微任务跑起来（_pump 从入队后就一直在跑）。
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  setUp(() {
    executor = _FakeExecutor();
    container = ProviderContainer(
      overrides: [taskQueueExecutorProvider.overrideWithValue(executor)],
    );
    addTearDown(container.dispose);
  });

  test('同一时刻只跑一个任务，结束后按入队顺序跑下一个', () async {
    final gate = Completer<void>();
    executor.gates['a'] = gate;

    final futures = [
      queue().enqueue(_task('a')),
      queue().enqueue(_task('b')),
      queue().enqueue(_task('c')),
    ];
    await settle();

    // 第一条占着队首，后面两条都在等。
    expect(executor.executed, ['a']);
    expect(snapshot().items.map((item) => item.taskId), ['a', 'b', 'c']);
    expect(snapshot().active?.status, TaskQueueStatus.running);
    expect(snapshot().waiting.map((item) => item.taskId), ['b', 'c']);

    gate.complete();
    await Future.wait(futures);

    expect(executor.executed, ['a', 'b', 'c']);
    expect(snapshot().items, isEmpty);
  });

  test('等待区里压缩任务排在同步任务前面，且同类保持入队顺序', () async {
    final gate = Completer<void>();
    executor.gates['run'] = gate;

    final futures = [
      queue().enqueue(_task('run')),
      queue().enqueue(_task('s1')),
      queue().enqueue(_task('c1', mode: TransferMode.compress)),
      queue().enqueue(_task('s2')),
      queue().enqueue(_task('c2', mode: TransferMode.compress)),
    ];
    await settle();

    expect(snapshot().waiting.map((item) => item.taskId), [
      'c1',
      'c2',
      's1',
      's2',
    ]);

    gate.complete();
    await Future.wait(futures);

    expect(executor.executed, ['run', 'c1', 'c2', 's1', 's2']);
  });

  test('任务失败不拦队列：下一个照常执行', () async {
    executor.results['a'] = const TaskRunResult(
      outcome: TaskRunOutcome.failure,
      code: 'run.failed',
    );

    final failed = await queue().enqueue(_task('a'));
    final succeeded = await queue().enqueue(_task('b'));

    expect(failed?.outcome, TaskRunOutcome.failure);
    expect(succeeded?.outcome, TaskRunOutcome.success);
    expect(executor.executed, ['a', 'b']);
    expect(snapshot().items, isEmpty);
  });

  test('取消等待中的任务：只出队，不产生执行', () async {
    final gate = Completer<void>();
    executor.gates['a'] = gate;

    final running = queue().enqueue(_task('a'));
    final waiting = queue().enqueue(_task('b'));
    await settle();

    final item = snapshot().waiting.single;
    queue().cancelWaiting(item.id);

    expect(await waiting, isNull);
    expect(snapshot().waiting, isEmpty);
    expect(executor.executed, ['a']);

    gate.complete();
    await running;
    expect(executor.executed, ['a']);
  });

  test('取消运行中的任务后接着跑下一个', () async {
    final gate = Completer<void>();
    executor.gates['a'] = gate;

    final running = queue().enqueue(_task('a'));
    final waiting = queue().enqueue(_task('b'));
    await settle();

    await queue().cancelActive();
    expect(executor.cancelled, ['a']);

    gate.complete();
    await Future.wait([running, waiting]);
    expect(executor.executed, ['a', 'b']);
  });

  test('暂停中的任务占住队首，继续之后才跑后面的', () async {
    executor.results['a'] = const TaskRunResult(outcome: TaskRunOutcome.paused);

    // 暂停的那一条会留在队列里，这次入队的 Future 要等到继续/丢弃后才收尾。
    final first = queue().enqueue(_task('a'));
    await settle();
    expect(snapshot().active?.status, TaskQueueStatus.paused);

    final next = queue().enqueue(_task('b'));
    await settle();
    // 队首暂停 = 队列阻塞：b 还在等。
    expect(executor.executed, ['a']);
    expect(snapshot().waiting.map((item) => item.taskId), ['b']);

    executor.results['a'] = const TaskRunResult(
      outcome: TaskRunOutcome.success,
    );
    await queue().resumeActive();

    expect(executor.resumed, ['a']);
    await first;
    await next;
    expect(executor.executed, ['a', 'b']);
    expect(snapshot().items, isEmpty);
  });

  test('继续队首暂停的任务：原地继续，不会再排一条重复项', () async {
    executor.results['a'] = const TaskRunResult(outcome: TaskRunOutcome.paused);
    final first = queue().enqueue(_task('a'));
    await settle();
    expect(snapshot().active?.status, TaskQueueStatus.paused);

    executor.results['a'] = const TaskRunResult(
      outcome: TaskRunOutcome.success,
    );
    final record = RunRecord(
      id: 'run-a',
      taskId: 'a',
      status: RunStatus.paused,
      startedAt: DateTime.utc(2026, 1, 1),
    );
    final result = await queue().enqueueResume(_task('a'), record);

    expect(result?.outcome, TaskRunOutcome.success);
    expect(executor.resumed, ['a']);
    expect(executor.executed, ['a']);
    expect(snapshot().items, isEmpty);
    await first;
  });

  test('丢掉暂停在队首的任务：记录标记取消，队列继续往下跑', () async {
    executor.results['a'] = const TaskRunResult(outcome: TaskRunOutcome.paused);
    final dropped = queue().enqueue(_task('a'));
    await settle();
    final next = queue().enqueue(_task('b'));

    await queue().cancelActive();

    expect(executor.abandoned, ['a']);
    expect(await dropped, isNull);
    await next;
    expect(executor.executed, ['a', 'b']);
    expect(snapshot().items, isEmpty);
  });

  test('同一任务重复入队只保留一条', () async {
    final gate = Completer<void>();
    executor.gates['a'] = gate;

    final first = queue().enqueue(_task('a'));
    final second = await queue().enqueue(_task('a'));
    await settle();

    expect(second, isNull);
    expect(snapshot().items.map((item) => item.taskId), ['a']);

    gate.complete();
    await first;
    expect(executor.executed, ['a']);
  });

  test('执行器抛错：按失败收尾并继续下一个，不把队列卡死', () async {
    executor.executeError = StateError('boom');

    final failed = await queue().enqueue(_task('a'));
    final next = await queue().enqueue(_task('b'));

    expect(failed?.outcome, TaskRunOutcome.failure);
    expect(next?.outcome, TaskRunOutcome.success);
    expect(executor.executed, ['a', 'b']);
    expect(snapshot().items, isEmpty);
  });

  test('继续时执行器抛错：按失败出队，后面的照常跑', () async {
    executor.results['a'] = const TaskRunResult(outcome: TaskRunOutcome.paused);
    final first = queue().enqueue(_task('a'));
    await settle();
    final next = queue().enqueue(_task('b'));

    executor.resumeError = StateError('boom');
    final result = await queue().enqueue(_task('a'));

    expect(result?.outcome, TaskRunOutcome.failure);
    await first;
    await next;
    expect(executor.executed, ['a', 'b']);
    expect(snapshot().items, isEmpty);
  });

  test('丢弃暂停项期间再点继续/执行：不会重新拉起旧项，也不会并发', () async {
    executor.results['a'] = const TaskRunResult(outcome: TaskRunOutcome.paused);
    final gate = Completer<void>();
    executor.abandonGate = gate;
    final dropped = queue().enqueue(_task('a'));
    await settle();
    final next = queue().enqueue(_task('b'));

    final cancelling = queue().cancelActive();
    // 同步移出：队首立刻不再是暂停项，此时点继续没有可继续的对象。
    expect(snapshot().items.any((item) => item.taskId == 'a'), isFalse);
    await queue().resumeActive();
    // 取消还没清理完时又点执行：新入队的任务要等旧记录清理完才开始。
    // 这次 a 不再暂停，否则重新入队的 a 又会停在暂停态。
    executor.results['a'] = const TaskRunResult(
      outcome: TaskRunOutcome.success,
    );
    final again = queue().enqueue(_task('a'));
    await settle();
    expect(executor.resumed, isEmpty);
    expect(executor.executed, ['a']);

    gate.complete();
    await cancelling;
    expect(await dropped, isNull);
    await next;
    await again;
    expect(executor.resumed, isEmpty);
    expect(executor.executed, ['a', 'b', 'a']);
    expect(snapshot().items, isEmpty);
  });

  test('任务已被删除：按取消收尾，队列继续', () async {
    executor.results['a'] = const TaskRunResult(
      outcome: TaskRunOutcome.cancelled,
      code: 'task.notFound',
    );

    final result = await queue().enqueue(_task('a'));
    final next = await queue().enqueue(_task('b'));

    expect(result?.outcome, TaskRunOutcome.cancelled);
    expect(next?.outcome, TaskRunOutcome.success);
    expect(executor.executed, ['a', 'b']);
  });
}
