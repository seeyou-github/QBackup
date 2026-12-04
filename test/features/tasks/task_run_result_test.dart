import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/features/tasks/application/task_run_result.dart';

void main() {
  test('结果按任务 id 分开保存，互不覆盖', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final results = container.read(taskRunResultsProvider.notifier);

    results.record(
      'a',
      const TaskRunResult(outcome: TaskRunOutcome.success, files: 1, bytes: 10),
    );
    results.record(
      'b',
      const TaskRunResult(outcome: TaskRunOutcome.failure, code: 'io.local'),
    );

    final state = container.read(taskRunResultsProvider);
    expect(state['a']!.outcome, TaskRunOutcome.success);
    expect(state['b']!.code, 'io.local');
  });

  test('开始新一次执行前可以清掉旧结论', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final results = container.read(taskRunResultsProvider.notifier);

    results.record('a', const TaskRunResult(outcome: TaskRunOutcome.failure));
    results.clear('a');
    expect(container.read(taskRunResultsProvider), isEmpty);

    // 清一个不存在的任务不应制造空条目。
    results.clear('missing');
    expect(container.read(taskRunResultsProvider), isEmpty);
  });

  test('结果只在内存里：新的容器（等价于重启软件）没有任何旧结论', () {
    final first = ProviderContainer();
    first
        .read(taskRunResultsProvider.notifier)
        .record('a', const TaskRunResult(outcome: TaskRunOutcome.success));
    expect(first.read(taskRunResultsProvider), isNotEmpty);
    first.dispose();

    final second = ProviderContainer();
    addTearDown(second.dispose);
    expect(second.read(taskRunResultsProvider), isEmpty);
  });
}
