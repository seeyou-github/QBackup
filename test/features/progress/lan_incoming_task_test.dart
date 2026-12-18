import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/app/providers.dart';
import 'package:qbackup/data/local/transfer_item_store.dart';
import 'package:qbackup/data/local/transfer_task_store.dart';
import 'package:qbackup/domain/models/lan_incoming.dart';
import 'package:qbackup/domain/models/transfer_task.dart';
import 'package:qbackup/features/progress/application/transfer_tasks_controller.dart';

class _MemoryTaskStore extends TransferTaskStore {
  _MemoryTaskStore() : super('');

  List<TransferTask> saved = [];
  int saves = 0;

  @override
  Future<List<TransferTask>> load() async => saved;

  @override
  Future<void> save(List<TransferTask> tasks) async {
    saved = [...tasks];
    saves++;
  }
}

void main() {
  late Directory dir;
  late _MemoryTaskStore store;
  late ProviderContainer container;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('qbackup_lan_incoming_');
    store = _MemoryTaskStore();
    container = ProviderContainer(
      overrides: [
        transferTaskStoreProvider.overrideWith((ref) async => store),
        transferItemStoreProvider.overrideWith(
          (ref) async => TransferItemStore(''),
        ),
      ],
    );
  });

  tearDown(() {
    container.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  TransferTasksState state() => container.read(transferTasksProvider);

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  void report(LanIncomingEvent event) =>
      container.read(transferTasksProvider.notifier).reportLanIncoming(event);

  final startedAt = DateTime.utc(2026, 12, 16, 10);

  LanIncomingEvent event(
    LanIncomingEventType type, {
    String taskId = 'lan-rx-1',
    String senderAlias = '客厅电脑',
    String label = '2 个文件',
    String rootPath = 'D:/recv',
    String path = '',
    String localPath = '',
    int size = 0,
    int totalFiles = 2,
    int totalBytes = 30,
    int doneFiles = 0,
    int failedFiles = 0,
    int doneBytes = 0,
    TransferTaskStatus? status,
    String? errorCode,
    String? errorMessage,
  }) => LanIncomingEvent(
    type: type,
    taskId: taskId,
    senderAlias: senderAlias,
    label: label,
    rootPath: rootPath,
    time: startedAt,
    totalFiles: totalFiles,
    totalBytes: totalBytes,
    doneFiles: doneFiles,
    failedFiles: failedFiles,
    doneBytes: doneBytes,
    path: path,
    localPath: localPath,
    size: size,
    status: status,
    errorCode: errorCode,
    errorMessage: errorMessage,
  );

  test('接收端进度页显示发送过来的任务，并随文件推进到部分完成', () async {
    report(event(LanIncomingEventType.started));
    await settle();

    var task = state().tasks.single;
    expect(task.incoming, isTrue);
    expect(task.kind, TransferTaskKind.download);
    expect(task.isUpload, isFalse);
    expect(task.label, '客厅电脑 · 2 个文件');
    expect(task.targetDir, 'D:/recv');
    expect(task.status, TransferTaskStatus.running);
    expect(task.totalFiles, 2);
    expect(task.totalBytes, 30);
    expect(state().progress[task.id], isNotNull);

    report(
      event(
        LanIncomingEventType.fileStarted,
        path: 'a.txt',
        localPath: 'D:/recv/a.txt',
        size: 10,
      ),
    );
    report(
      event(
        LanIncomingEventType.fileProgress,
        path: 'a.txt',
        localPath: 'D:/recv/a.txt',
        size: 10,
        doneBytes: 5,
      ),
    );
    await settle();
    expect(state().progress['lan-rx-1']!.doneBytes, 5);
    expect(state().files['lan-rx-1']!.inFlightBytes('a.txt'), 5);

    report(
      event(
        LanIncomingEventType.fileCompleted,
        path: 'a.txt',
        localPath: 'D:/recv/a.txt',
        size: 10,
        doneBytes: 10,
        doneFiles: 1,
      ),
    );
    await settle();
    expect(state().progress['lan-rx-1']!.doneFiles, 1);
    expect(state().progress['lan-rx-1']!.doneBytes, 10);

    report(
      event(
        LanIncomingEventType.fileStarted,
        path: 'b.txt',
        localPath: 'D:/recv/b.txt',
        size: 20,
      ),
    );
    report(
      event(
        LanIncomingEventType.fileFailed,
        path: 'b.txt',
        localPath: 'D:/recv/b.txt',
        size: 20,
      ),
    );
    report(
      event(
        LanIncomingEventType.finished,
        doneFiles: 1,
        failedFiles: 1,
        doneBytes: 10,
        status: TransferTaskStatus.partial,
        errorCode: 'lan.verify.md5Mismatch',
        errorMessage: '文件 MD5 校验未通过',
      ),
    );
    await settle();

    task = state().tasks.single;
    expect(task.status, TransferTaskStatus.partial);
    expect(task.doneFiles, 1);
    expect(task.failedFiles, 1);
    expect(task.doneBytes, 10);
    expect(task.totalBytes, 30);
    expect(task.finishedAt, isNotNull);
    expect(task.errorCode, 'lan.verify.md5Mismatch');
    expect(task.errorMessage, '文件 MD5 校验未通过');
    expect(state().progress, isEmpty);
    // 逐文件明细：两个文件都在，状态分别是已完成 / 失败。
    final files = state().files['lan-rx-1']!;
    expect([for (final item in files.items) item.remote], ['a.txt', 'b.txt']);
    expect(files.stateOf('a.txt'), TransferFileState.complete);
    expect(files.stateOf('b.txt'), TransferFileState.failed);
    // 落盘记录带着「接收任务」标记，重启后仍按只读任务展示。
    expect(store.saved.single.incoming, isTrue);
    expect(store.saved.single.status, TransferTaskStatus.partial);
  });

  test('同一发送端任务重跑时复用同一条记录并清掉上次结果', () async {
    report(event(LanIncomingEventType.started, taskId: 'lan-rx-2'));
    report(
      event(
        LanIncomingEventType.finished,
        taskId: 'lan-rx-2',
        status: TransferTaskStatus.failed,
        failedFiles: 2,
        errorCode: 'lan.upload.incomplete',
      ),
    );
    await settle();

    expect(state().tasks.single.status, TransferTaskStatus.failed);

    report(
      event(
        LanIncomingEventType.started,
        taskId: 'lan-rx-2',
        label: '重试文件',
        totalFiles: 1,
        totalBytes: 10,
      ),
    );
    await settle();

    final task = state().tasks.single;
    expect(task.status, TransferTaskStatus.running);
    expect(task.label, '客厅电脑 · 重试文件');
    expect(task.errorCode, isNull);
    expect(task.finishedAt, isNull);
    expect(task.totalFiles, 1);
    expect(state().progress['lan-rx-2'], isNotNull);
  });

  test('接收任务不响应暂停与重试（由发送端驱动）', () async {
    report(event(LanIncomingEventType.started, taskId: 'lan-rx-3'));
    report(
      event(
        LanIncomingEventType.finished,
        taskId: 'lan-rx-3',
        status: TransferTaskStatus.failed,
        errorCode: 'lan.upload.incomplete',
      ),
    );
    await settle();

    final notifier = container.read(transferTasksProvider.notifier);
    await notifier.retry('lan-rx-3');
    await settle();
    expect(state().tasks.single.status, TransferTaskStatus.failed);
    expect(state().tasks.single.errorCode, 'lan.upload.incomplete');
  });

  test('接收端同步发送端的暂停、继续与取消状态', () async {
    report(event(LanIncomingEventType.started, taskId: 'lan-rx-4'));
    report(
      event(
        LanIncomingEventType.fileStarted,
        taskId: 'lan-rx-4',
        path: 'a.txt',
        localPath: 'D:/recv/a.txt',
        size: 10,
      ),
    );
    report(
      event(
        LanIncomingEventType.fileProgress,
        taskId: 'lan-rx-4',
        path: 'a.txt',
        localPath: 'D:/recv/a.txt',
        size: 10,
        doneBytes: 4,
      ),
    );
    await settle();
    expect(state().tasks.single.status, TransferTaskStatus.running);

    report(
      event(
        LanIncomingEventType.paused,
        taskId: 'lan-rx-4',
        doneFiles: 0,
        failedFiles: 0,
        doneBytes: 4,
      ),
    );
    await settle();
    var task = state().tasks.single;
    expect(task.status, TransferTaskStatus.paused);
    expect(task.doneBytes, 4);
    expect(task.finishedAt, isNotNull);
    expect(state().progress['lan-rx-4']!.doneBytes, 4);

    report(
      event(
        LanIncomingEventType.resumed,
        taskId: 'lan-rx-4',
        doneFiles: 0,
        failedFiles: 0,
        doneBytes: 4,
      ),
    );
    await settle();
    task = state().tasks.single;
    expect(task.status, TransferTaskStatus.running);
    expect(task.finishedAt, isNull);
    expect(task.doneBytes, 4);

    report(
      event(
        LanIncomingEventType.finished,
        taskId: 'lan-rx-4',
        status: TransferTaskStatus.cancelled,
        doneFiles: 0,
        failedFiles: 0,
        doneBytes: 4,
      ),
    );
    await settle();
    task = state().tasks.single;
    expect(task.status, TransferTaskStatus.cancelled);
    expect(task.errorCode, isNull);
    expect(task.finishedAt, isNotNull);
    expect(state().progress, isEmpty);
  });

  test('传输任务序列化保留 incoming 标记', () {
    final task = TransferTask(
      id: 'lan-rx-1',
      label: '客厅电脑 · a.txt',
      kind: TransferTaskKind.download,
      targetDir: 'D:/recv',
      status: TransferTaskStatus.success,
      startedAt: DateTime.utc(2026, 12, 16, 10),
      finishedAt: DateTime.utc(2026, 12, 16, 10, 1),
      totalFiles: 1,
      doneFiles: 1,
      incoming: true,
    );
    final roundTrip = TransferTask.fromJson(task.toJson());
    expect(roundTrip.incoming, isTrue);
    expect(roundTrip.label, task.label);
    // 普通任务不写这个字段，旧记录解析后同样是 false。
    final normal = task.copyWith();
    expect(
      TransferTask.fromJson({'id': 'dl-1', 'label': 'old', 'status': 'success'})
          .incoming,
      isFalse,
    );
    expect(normal.incoming, isTrue);
  });
}
