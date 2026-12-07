import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/repos/run_repository.dart';
import 'package:qbackup/data/repos/task_repository.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/run_item.dart';
import 'package:qbackup/domain/models/run_record.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';

import '../../support/tmp_config.dart';

RunRecord record(
  String id, {
  String taskId = 't1',
  RunStatus status = RunStatus.running,
  RunPhase phase = RunPhase.transfer,
  DateTime? startedAt,
  int doneFiles = 0,
  Map<String, dynamic> checkpoint = const {},
}) => RunRecord(
  id: id,
  taskId: taskId,
  status: status,
  phase: phase,
  startedAt: startedAt ?? DateTime.utc(2026, 12, 1, 8),
  doneFiles: doneFiles,
  plannedFiles: 3,
  plannedBytes: 300,
  checkpoint: checkpoint,
);

void main() {
  late RunRepository repo;

  setUp(() async {
    await resetTmpConfig();
    repo = RunRepository.inDirectory(await tmpRunDirectory());
    await TaskRepository(tmpTasks()).insert(
      Task(
        id: 't1',
        name: '任务',
        direction: SyncDirection.localToRemoteSync,
        local: const LocalRoot.path('/data'),
        remote: const WebDavTarget(remoteId: 'r1', path: ''),
        createdAt: DateTime.utc(2026, 12, 1),
        updatedAt: DateTime.utc(2026, 12, 1),
      ),
    );
    await TaskRepository(tmpTasks()).insert(
      Task(
        id: 't2',
        name: '另一任务',
        direction: SyncDirection.localToRemoteSync,
        local: const LocalRoot.path('/data2'),
        remote: const WebDavTarget(remoteId: 'r1', path: ''),
        createdAt: DateTime.utc(2026, 12, 1),
        updatedAt: DateTime.utc(2026, 12, 1),
      ),
    );
  });

  tearDown(() => repo.dispose());

  test('save/find 往返（含检查点与错误摘要）', () async {
    final original =
        record(
          'run-1',
          checkpoint: {
            'completed': ['a.txt'],
            'failed': {'b.txt': 'net.timeout'},
          },
        ).copyWith(
          error: const AppErrorSummary(
            code: 'run.partial',
            message: '2 failed',
          ),
          finishedAt: DateTime.utc(2026, 12, 1, 9),
        );
    await repo.save(original);

    final loaded = (await repo.find('run-1'))!;
    expect(loaded.status, RunStatus.running);
    expect(loaded.phase, RunPhase.transfer);
    expect(loaded.doneFiles, 0);
    expect(loaded.error!.code, 'run.partial');
    expect(loaded.checkpoint['completed'], ['a.txt']);
    expect(loaded.checkpoint['failed'], {'b.txt': 'net.timeout'});
    expect(loaded.finishedAt, DateTime.utc(2026, 12, 1, 9));
  });

  test('update 覆盖状态与进度', () async {
    await repo.save(record('run-1'));
    await repo.update(
      record(
        'run-1',
        status: RunStatus.success,
        phase: RunPhase.finalize,
        doneFiles: 3,
      ),
    );
    final loaded = (await repo.find('run-1'))!;
    expect(loaded.status, RunStatus.success);
    expect(loaded.doneFiles, 3);
  });

  test('latestForTask 按 startedAt 倒序，limit 生效', () async {
    await repo.save(record('old', startedAt: DateTime.utc(2026, 12, 1, 8)));
    await repo.save(record('new', startedAt: DateTime.utc(2026, 12, 1, 10)));
    await repo.save(record('mid', startedAt: DateTime.utc(2026, 12, 1, 9)));
    await repo.save(record('other-task', taskId: 't2'));

    expect((await repo.latestForTask('t1'))!.id, 'new');
    final listed = await repo.listForTask('t1', limit: 2);
    expect([for (final item in listed) item.id], ['new', 'mid']);
  });

  test('interruptRunning 仅标记 running 记录', () async {
    await repo.save(record('running', status: RunStatus.running));
    await repo.save(record('done', status: RunStatus.success));

    final changed = await repo.interruptRunning();
    expect(changed, 1);
    expect((await repo.find('running'))!.status, RunStatus.interrupted);
    expect((await repo.find('running'))!.finishedAt, isNotNull);
    expect((await repo.find('done'))!.status, RunStatus.success);
  });

  test('recordItem 写入 run_items', () async {
    await repo.save(record('run-1'));
    await repo.upsertItem(
      runId: 'run-1',
      relPath: 'a.txt',
      action: 'add',
      status: 'ok',
      bytes: 42,
    );

    final items = await repo.listItems('run-1');
    expect(items.single.relPath, 'a.txt');
    expect(items.single.size, 42);
    expect(items.single.status, RunItemStatus.ok);
  });
}
