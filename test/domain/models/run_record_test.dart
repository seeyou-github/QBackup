import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/run_record.dart';

void main() {
  test('运行记录 JSON 往返（含错误与检查点）', () {
    final record = RunRecord(
      id: 'run-1',
      taskId: 't1',
      status: RunStatus.partial,
      phase: RunPhase.transfer,
      startedAt: DateTime.utc(2026, 2, 1, 8),
      finishedAt: DateTime.utc(2026, 2, 1, 9),
      plannedFiles: 10,
      plannedBytes: 1024,
      doneFiles: 8,
      doneBytes: 800,
      deletedFiles: 1,
      skippedFiles: 2,
      error: const AppErrorSummary(code: 'network.timeout', message: '超时'),
      checkpoint: const {
        'phase': 'transfer',
        'completed': ['a/b.jpg'],
        'stats': {'bytes': 800},
      },
    );
    expect(RunRecord.fromJson(record.toJson()).toJson(), record.toJson());
  });

  test('缺省字段使用默认值', () {
    final record = RunRecord.fromJson(const {'id': 'r', 'taskId': 't'});
    expect(record.status, RunStatus.pending);
    expect(record.phase, RunPhase.idle);
    expect(record.finishedAt, isNull);
    expect(record.error, isNull);
    expect(record.checkpoint, isEmpty);
    expect(record.startedAt.millisecondsSinceEpoch, 0);
  });

  test('未知枚举抛 FormatException', () {
    expect(
      () => RunRecord.fromJson(const {
        'id': 'r',
        'taskId': 't',
        'status': 'paused',
      }),
      throwsFormatException,
    );
  });

  test('AppErrorSummary 省略空消息', () {
    const summary = AppErrorSummary(code: 'disk.full');
    expect(summary.toJson(), {'code': 'disk.full'});
  });
}
