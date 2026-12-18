import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../data/services/remote_download_service.dart';
import '../../../data/services/remote_upload_service.dart';
import '../../../data/webdav/range_download.dart';
import '../../../domain/models/lan_incoming.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/remote_entry.dart';
import '../../../domain/models/run_record.dart';
import '../../../domain/models/transfer_task.dart';
import '../../../domain/run/progress.dart';
import '../../../domain/rules/path_utils.dart';
import '../../../domain/services/remote_service.dart';
import '../../../platform/foreground_service.dart';

/// 传输任务列表 + 运行中任务的实时进度。
class TransferTasksState {
  const TransferTasksState({
    this.tasks = const [],
    this.progress = const {},
    this.files = const {},
    this.cancelling = const {},
    this.pausing = const {},
    this.loaded = false,
  });

  /// 最新的在前（含已结束的，永久保留）。
  final List<TransferTask> tasks;

  /// 正在跑的任务的实时进度（速度/剩余时间这些不落盘的指标）。
  final Map<String, RunProgress> progress;

  /// 逐文件明细（下载 / 上传的「文件列表」弹框用）：taskId → 整份清单与
  /// 每项状态。
  ///
  /// 运行期在内存，另外按任务单独落盘（`TransferItemStore`）；这里只放
  /// 已经读进内存的那些，重启后要等弹框打开 / 继续传输时才按需读回来。
  final Map<String, TransferFileProgress> files;

  /// 已点取消、但还在收尾的任务。
  final Set<String> cancelling;

  /// 已点暂停、但还在等当前文件收尾的任务。
  final Set<String> pausing;

  /// 持久化记录是否读完；读完前后列表都可以显示（先显示空）。
  final bool loaded;

  TransferTasksState copyWith({
    List<TransferTask>? tasks,
    Map<String, RunProgress>? progress,
    Map<String, TransferFileProgress>? files,
    Set<String>? cancelling,
    Set<String>? pausing,
    bool? loaded,
  }) => TransferTasksState(
    tasks: tasks ?? this.tasks,
    progress: progress ?? this.progress,
    files: files ?? this.files,
    cancelling: cancelling ?? this.cancelling,
    pausing: pausing ?? this.pausing,
    loaded: loaded ?? this.loaded,
  );
}

final transferTasksProvider =
    NotifierProvider<TransferTasksController, TransferTasksState>(
      TransferTasksController.new,
    );

/// 一条正在跑的传输：只活在本进程里，结束后立刻从表里摘掉。
///
/// 留着底层服务是为了「停止」：只置标记的话，正在流的大文件会一直传完
/// （可能几分钟），用户看到的就是「点了没反应」。
class _RunningTransfer {
  _RunningTransfer(this.service, {this.remote});

  final RemoteService service;

  /// 上传任务的远端配置：局域网批次状态同步需要它；下载任务为空。
  final RemoteConfig? remote;

  /// 最近一次已同步给接收端的批次状态（避免重复发同一状态）。
  RemoteUploadBatchState? batchStateNotified;

  /// 已经要求停止（取消或暂停都算）。
  bool stopped = false;

  /// 停止的原因是「暂停」：收尾记 paused 并保留计划，界面给「继续」。
  bool pausing = false;

  /// 正处在定计划阶段（上传逐个 stat 本地文件 / 下载列举远端目录树）。
  ///
  /// 这期间被叫停时，两个计划实现都会提前收手，返回的清单是**不完整**的；
  /// 拿它当「剩余计划」继续，没被列到的文件会被静默丢掉。所以计划阶段的暂停
  /// 按取消处理（见 [TransferTasksController.pause]）。
  bool planning = false;
}

/// 一批传输的收尾数字。
typedef _Outcome = ({
  int done,
  int failed,
  String? errorCode,
  String? errorMessage,
});

/// 远端传输（下载 / 上传）的任务链。
///
/// 和 [RunController] 分开是刻意的：那里是「一次只能跑一个任务」的运行态，
/// 传输却要一条一条留在进度页里（第二条不能把第一条顶掉），而且不需要
/// 清单/校验/日志。所以传输自己记账：开始就把任务写进列表并落盘，跑完再落
/// 一次；同时允许多条并行，互不干扰。
class TransferTasksController extends Notifier<TransferTasksState> {
  final ForegroundService _foreground = ForegroundService();
  final Map<String, _RunningTransfer> _running = {};

  /// 拖出导出任务的等待队列：同一时刻只跑一条，其余在进度页显示「等待执行」。
  final List<String> _exportQueue = [];
  final Set<String> _exportTaskIds = {};
  final Map<String, RemoteConfig> _exportRemotes = {};
  final Map<String, List<RemoteEntry>> _exportEntries = {};
  final Map<String, void Function(TransferTask task, bool ok)> _exportSettled =
      {};
  final Map<String, String> _exportTaskByKey = {};
  bool _exportPumping = false;

  /// 在跑任务的进度泵：定时刷新快照时按 id 找回各自的聚合器。
  final Map<String, _ProgressPump> _pumps = {};

  /// 正在接收的局域网任务（发送端推过来的进度）。
  final Map<String, _IncomingTransfer> _incoming = {};
  StreamSubscription<LanIncomingEvent>? _incomingSub;

  /// 明细写盘的防抖定时器：文件一个个传完时不能每次都整份重写（清单可能上
  /// 千条）。上传 2 秒一次，下载 20 秒一次；收尾时强制写。
  final Map<String, Timer> _itemSaveTimers = {};

  /// 每条任务的明细写入串成一条链：定时器和收尾可能同时触发，两个
  /// `writeAsString` 写同一个文件会把 JSON 写坏。
  final Map<String, Future<void>> _itemWrites = {};

  int _foregroundRefs = 0;
  bool _disposed = false;

  /// 实时进度（网速 / 剩余时间）推给界面的节拍。
  ///
  /// 默认按「后台」算：没人看的时候没必要频繁重建界面。进度页可见时会把它
  /// 调到 5 秒（见 [setProgressPublishInterval]），与网速的平滑窗口一致。
  Duration _publishInterval = const Duration(seconds: 5);

  /// 首次读取持久化记录的完成信号：新增任务必须等它读完再插、否则会被
  /// 「读到的旧列表」覆盖掉。
  late Future<void> _ready;

  @override
  TransferTasksState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _incomingSub?.cancel();
      _incomingSub = null;
      _incoming.clear();
      for (final timer in _itemSaveTimers.values) {
        timer.cancel();
      }
      _itemSaveTimers.clear();
    });
    // 记录读取不能阻塞首帧：先把空列表交出去，读完再通知一次。
    _ready = _loadSaved();
    // 接收端进度页也要能看到别人发过来的局域网任务。
    _incomingSub = ref
        .watch(lanRuntimeProvider)
        .incomingEvents
        .listen(reportLanIncoming);
    return const TransferTasksState();
  }

  /// 接收端收到局域网发送任务的进度事件（同一发送端任务归成一条记录）。
  void reportLanIncoming(LanIncomingEvent event) {
    unawaited(
      _ready.then((_) {
        if (_disposed) return;
        _applyLanIncoming(event);
      }),
    );
  }

  /// 调整实时进度的刷新节拍。
  ///
  /// 进度页把它设为 5 秒；与展示的平滑网速同窗口，数字之间对得上。
  void setProgressPublishInterval(Duration value) {
    if (value <= Duration.zero || value == _publishInterval) return;
    _publishInterval = value;
  }

  /// 重算并发布所有在跑任务的进度快照。
  ///
  /// 网速和剩余时间都是按时间窗口算的：建目录、等服务端响应、代理缓冲区排空
  /// 这些空档里没有字节回调，只靠回调发布的话数字会停在最后一刻（看起来就是
  /// 「网速一直是 64 KB/s、剩余时间一直不变」）。定时调一次这里，让空档期的
  /// 速度自然衰减、剩余时间跟着更新。
  void refreshProgress() {
    if (_disposed || _pumps.isEmpty) return;
    final next = <String, RunProgress>{...state.progress};
    for (final entry in _pumps.entries) {
      next[entry.key] = entry.value.aggregator.snapshot();
    }
    for (final entry in _incoming.entries) {
      next[entry.key] = entry.value.aggregator.snapshot();
    }
    // 只换 progress，不碰 tasks：进度页是按 tasks 的整体身份订阅的，
    // 这样列表和整页都不会跟着重建（见 ProgressPage.build）。
    _publish(progress: next);
  }

  Future<void> _loadSaved() async {
    try {
      final store = await ref.read(transferTaskStoreProvider.future);
      final saved = await store.load();
      // 上次没跑完就退出了：标成「已中断」，否则会一直显示「运行中」。
      // 暂停的记录保持暂停——那是用户自己停的，还等着「继续」。
      final tasks = [
        for (final task in saved)
          task.active || task.queued
              ? task.copyWith(status: TransferTaskStatus.interrupted)
              : task,
      ];
      _publish(tasks: tasks, loaded: true);
      // 记录最多 100 条，被挤出去的明细也顺手删掉，别让 items/ 一直攒。
      // 这要列目录、删文件，放后台跑：读记录不能卡住「新任务入列」。
      unawaited(_pruneItems({for (final task in tasks) task.id}));
    } on Object catch (error) {
      AppLogger.instance.warn('transfer', 'tasks.loadFailed', {
        'message': '$error',
      });
      _publish(loaded: true);
    }
  }

  /// 后台清掉已不在记录里的明细文件（保留 [keep] 里的任务）。
  Future<void> _pruneItems(Set<String> keep) async {
    if (_disposed) return;
    try {
      final items = await ref.read(transferItemStoreProvider.future);
      await items.prune(keep);
    } on Object catch (error) {
      AppLogger.instance.warn('transfer', 'items.pruneFailed', {
        'message': '$error',
      });
    }
  }

  /// 开始一条下载：立刻进列表并落盘，随后在后台跑，**不阻塞调用方**。
  ///
  /// 并发是允许的：每条传输有自己的连接与停止标记，一条失败/取消不影响别的。
  Future<void> startDownload({
    required RemoteConfig remote,
    required List<RemoteEntry> entries,
    required String targetDir,
    required String label,
  }) async {
    final task = await _enqueue(
      kind: TransferTaskKind.download,
      label: label,
      targetDir: targetDir,
      remote: remote,
    );
    await _downloadEntries(task, remote, entries);
  }

  /// 入队一条「拖出导出」下载任务：按 [dedupeKey] 去重，排队串行执行（同一
  /// 时刻只跑一条），完成后回调 [onSettled] 供调用方补投递到目标位置。
  ///
  /// 同 key 的任务还在排队 / 运行 / 暂停时直接复用，不新建任务。
  Future<String> enqueueExportDownload({
    required RemoteConfig remote,
    required List<RemoteEntry> entries,
    required String targetDir,
    required String label,
    required String dedupeKey,
    required void Function(TransferTask task, bool ok) onSettled,
  }) async {
    await _ready;
    final existingId = _exportTaskByKey[dedupeKey];
    if (existingId != null) {
      final existing = _find(existingId);
      if (existing != null &&
          (existing.queued || existing.active || existing.paused)) {
        _exportSettled[existingId] = onSettled;
        AppLogger.instance.info('transfer', 'export.duplicate', {
          'id': existingId,
          'status': existing.status.name,
        });
        return existingId;
      }
      _exportTaskByKey.remove(dedupeKey);
    }
    final task = TransferTask(
      id: 'dl-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}',
      label: label,
      kind: TransferTaskKind.download,
      remoteId: remote.id,
      targetDir: targetDir,
      status: TransferTaskStatus.queued,
      startedAt: DateTime.now().toUtc(),
    );
    _publish(tasks: [task, ...state.tasks]);
    await _persist();
    _exportTaskIds.add(task.id);
    _exportTaskByKey[dedupeKey] = task.id;
    _exportRemotes[task.id] = remote;
    _exportEntries[task.id] = entries;
    _exportSettled[task.id] = onSettled;
    _exportQueue.add(task.id);
    AppLogger.instance.info('transfer', 'export.enqueue', {
      'id': task.id,
      'remote': remote.name,
      'label': label,
      'target': targetDir,
      'waiting': _exportQueue.length,
    });
    unawaited(_pumpExportQueue());
    return task.id;
  }

  /// 跑一条导出任务：和普通下载走同一条下载管线，只是目标目录是拖出缓存目录。
  Future<void> _downloadEntries(
    TransferTask task,
    RemoteConfig remote,
    List<RemoteEntry> entries,
  ) async {
    final service = ref.read(remoteServiceProvider);
    final running = _RunningTransfer(service);
    final download = RemoteDownloadService(
      service: service,
      remote: remote,
      targetDir: task.targetDir,
      isCancelled: () => running.stopped,
      // 暂停保留 .partial，继续时续传；取消才清掉半成品。
      isPausing: () => running.pausing,
    );
    _running[task.id] = running;
    await _foregroundBegin(task.label);
    try {
      await _execute(
        task,
        running,
        plan: () async => [
          for (final item in await download.plan(entries))
            TransferPlanItem(
              local: item.localPath,
              remote: item.entry.path,
              size: item.size,
            ),
        ],
        run: (items, onFile, onBytes) async {
          final byKey = {for (final item in items) item.key: item};
          final outcome = await download.run(
            [
              for (final item in items)
                RemoteDownloadItem(
                  entry: RemoteEntry(
                    path: item.remote,
                    isDirectory: false,
                    size: item.size,
                  ),
                  localPath: item.local,
                ),
            ],
            onFile: (item, ok) => onFile(byKey[item.entry.path]!, ok),
            onBytes: (item, done) => onBytes(byKey[item.entry.path]!, done),
          );
          return (
            done: outcome.done,
            failed: outcome.failed,
            errorCode: outcome.errorCode,
            errorMessage: outcome.errorMessage,
          );
        },
      );
    } finally {
      await _release(task.id);
    }
  }

  /// 推进导出队列：前面的导出任务跑完（或没有）时，取出队首开始执行。
  Future<void> _pumpExportQueue() async {
    if (_exportPumping || _disposed) return;
    _exportPumping = true;
    try {
      while (!_disposed) {
        // 同一时刻只跑一个导出任务；有暂停的导出任务时也挡住后面的。
        final blocked = state.tasks.any(
          (task) =>
              _exportTaskIds.contains(task.id) &&
              (task.status == TransferTaskStatus.running ||
                  task.status == TransferTaskStatus.paused),
        );
        if (blocked) break;
        if (_exportQueue.isEmpty) break;
        final id = _exportQueue.removeAt(0);
        final task = _find(id);
        if (task == null || !task.queued) continue;
        final remote = _exportRemotes[id];
        final entries = _exportEntries[id];
        if (remote == null || entries == null) {
          await _finish(id, TransferTaskStatus.failed, 'remote.notFound');
          _notifyExportSettled(id);
          continue;
        }
        _patch(
          id,
          (value) => value.copyWith(
            status: TransferTaskStatus.running,
            clearError: true,
          ),
        );
        AppLogger.instance.info('transfer', 'export.start', {
          'id': id,
          'label': task.label,
        });
        try {
          await _downloadEntries(task, remote, entries);
        } on Object catch (error, stack) {
          AppLogger.instance.exception(
            'transfer',
            'export.failed',
            error,
            stack,
            {'id': id},
          );
          if (_exportTaskIds.contains(id)) {
            await _finish(id, TransferTaskStatus.failed, 'remote.failed');
            _notifyExportSettled(id);
          }
        }
      }
    } finally {
      _exportPumping = false;
    }
  }

  /// 导出任务进入终态（成功 / 失败 / 取消）后回调调用方，并清理导出记录。
  void _notifyExportSettled(String id) {
    if (!_exportTaskIds.contains(id)) return;
    final task = _find(id);
    if (task == null) {
      _exportTaskIds.remove(id);
      _exportTaskByKey.removeWhere((_, taskId) => taskId == id);
      _exportRemotes.remove(id);
      _exportEntries.remove(id);
      _exportSettled.remove(id);
      unawaited(_pumpExportQueue());
      return;
    }
    // 排队 / 运行中 / 暂停都不算终态：暂停保留导出记录，等继续或取消再收尾。
    if (task.queued || task.active || task.paused) return;
    _exportTaskIds.remove(id);
    _exportTaskByKey.removeWhere((_, taskId) => taskId == id);
    _exportRemotes.remove(id);
    _exportEntries.remove(id);
    final callback = _exportSettled.remove(id);
    callback?.call(task, task.status == TransferTaskStatus.success);
    unawaited(_pumpExportQueue());
  }

  /// 开始一条上传：语义与 [startDownload] 一致，只是方向反过来。
  ///
  /// [files] 是「本地绝对路径 → 远端目标路径」，目录上传时由调用方展开好。
  Future<void> startUpload({
    required RemoteConfig remote,
    required List<({String local, String remote})> files,
    required String targetDir,
    required String label,
  }) async {
    final task = await _enqueue(
      kind: TransferTaskKind.upload,
      label: label,
      targetDir: targetDir,
      remote: remote,
    );
    final service = ref.read(remoteServiceProvider);
    final running = _RunningTransfer(service, remote: remote);
    final upload = RemoteUploadService(
      service: service,
      remote: remote,
      isCancelled: () => running.stopped,
      batchBuilder: (items) => _uploadBatchFor(task, items),
    );
    _running[task.id] = running;
    await _foregroundBegin(task.label);
    try {
      await _execute(
        task,
        running,
        plan: () async => [
          for (final item in await upload.plan(files))
            TransferPlanItem(
              local: item.localPath,
              remote: item.remotePath,
              size: item.size,
            ),
        ],
        run: (items, onFile, onBytes) async {
          final byKey = {for (final item in items) item.key: item};
          final outcome = await upload.run(
            [
              for (final item in items)
                RemoteUploadItem(
                  localPath: item.local,
                  remotePath: item.remote,
                  size: item.size,
                ),
            ],
            onFile: (item, ok) => onFile(byKey[item.remotePath]!, ok),
            onBytes: (item, done) => onBytes(byKey[item.remotePath]!, done),
          );
          return (
            done: outcome.done,
            failed: outcome.failed,
            errorCode: outcome.errorCode,
            errorMessage: outcome.errorMessage,
          );
        },
      );
    } finally {
      await _release(task.id);
    }
  }

  /// 继续一条被暂停的传输：计划里只剩没传完的项，已完成的文件不再重做。
  ///
  /// 停在半路的那个文件不在「已完成」集合里，会重新走一次传输：下载由
  /// `RangeDownloader` 从 `.partial` / 已完成分段续传；上传是整文件 PUT，
  /// 服务端不保留半成品，只能重传这一个文件。
  Future<void> resume(String id) async {
    await _ready;
    final task = _find(id);
    if (task == null || task.incoming || !task.paused || task.plan.isEmpty) {
      return;
    }
    final remote = await ref
        .read(remoteRepositoryProvider)
        .findById(task.remoteId);
    if (remote == null) {
      await _finish(id, TransferTaskStatus.failed, 'remote.notFound');
      return;
    }
    // 状态先回到「运行中」：界面立刻从「继续」变回进度条。
    _patch(
      id,
      (value) =>
          value.copyWith(status: TransferTaskStatus.running, clearError: true),
    );
    AppLogger.instance.info('transfer', 'resume', {
      'id': id,
      'kind': task.kind.name,
      'remaining': task.plan.length,
    });
    await _runItems(id, task, remote, task.plan);
  }

  /// 重试一条已结束、还有没传完文件的传输（网络重试仍失败后的「重试」）。
  ///
  /// 只重跑失败 / 未完成的文件：已完成的保留；下载从 `.partial` / 已完成
  /// 分段续传，上传只重传失败的那个文件，所以重试不丢已完成文件的进度。
  Future<void> retry(String id) async {
    await _ready;
    final task = _find(id);
    if (task == null || task.incoming || task.active || task.paused) return;
    if (_running.containsKey(id)) return;
    if (task.errorCode == null || task.errorCode == 'run.cancelled') return;
    final files = await ensureFiles(id);
    if (files == null) return;
    // 失败项优先；没有明确失败标记时退回「所有还没完成的项」（例如中途被
    // 致命错误打断，后面的文件根本没开始）。
    final pending = [
      for (final item in files.items)
        if (!files.done.contains(item.key)) item,
    ];
    if (pending.isEmpty) return;
    final remote = await ref
        .read(remoteRepositoryProvider)
        .findById(task.remoteId);
    if (remote == null) {
      await _finish(id, TransferTaskStatus.failed, 'remote.notFound');
      return;
    }
    // 清掉失败 / 在途标记：界面回到「待传」，重跑时再按结果标 active / 完成。
    for (final item in pending) {
      files.failed.remove(item.key);
      files.inFlight.remove(item.key);
    }
    _patch(
      id,
      (value) => value.copyWith(
        status: TransferTaskStatus.running,
        clearError: true,
        clearFinishedAt: true,
        plan: pending,
      ),
    );
    _scheduleItemSave(id, immediate: true);
    AppLogger.instance.info('transfer', 'retry', {
      'id': id,
      'kind': task.kind.name,
      'remaining': pending.length,
    });
    await _runItems(id, task, remote, pending);
  }

  /// 跑一组已确定的项（继续 / 重试共用）：建服务、挂进度泵、收尾。
  Future<void> _runItems(
    String id,
    TransferTask task,
    RemoteConfig remote,
    List<TransferPlanItem> items,
  ) async {
    final service = ref.read(remoteServiceProvider);
    final running = _RunningTransfer(
      service,
      remote: task.isUpload ? remote : null,
    );
    _running[id] = running;
    await _foregroundBegin(task.label);
    final download = task.isUpload
        ? null
        : RemoteDownloadService(
            service: service,
            remote: remote,
            targetDir: task.targetDir,
            isCancelled: () => running.stopped,
            isPausing: () => running.pausing,
          );
    final upload = task.isUpload
        ? RemoteUploadService(
            service: service,
            remote: remote,
            isCancelled: () => running.stopped,
            batchBuilder: (items) => _uploadBatchFor(task, items),
          )
        : null;
    try {
      // 已完成的字节按「整份清单里标记 done 的项」重算，而不是直接读
      // task.doneBytes：暂停记录里的 doneBytes 含在途文件已传的部分（界面要
      // 用它显示停在哪），续跑时那部分会由服务的首个进度回调重新上报，若把它
      // 当基数会重复计数、总大小也会被撑大。
      final files = await ensureFiles(id);
      final baseDoneFiles = files?.done.length ?? task.doneFiles;
      final baseDoneBytes = files == null
          ? task.doneBytes
          : _sumDoneBytes(files.done, files.items);
      await _execute(
        task,
        running,
        baseDoneFiles: baseDoneFiles,
        baseDoneBytes: baseDoneBytes,
        plan: () async => items,
        run: (items, onFile, onBytes) async {
          final byKey = {for (final item in items) item.key: item};
          if (upload != null) {
            final outcome = await upload.run(
              [
                for (final item in items)
                  RemoteUploadItem(
                    localPath: item.local,
                    remotePath: item.remote,
                    size: item.size,
                  ),
              ],
              onFile: (item, ok) => onFile(byKey[item.remotePath]!, ok),
              onBytes: (item, done) => onBytes(byKey[item.remotePath]!, done),
            );
            return (
              done: outcome.done,
              failed: outcome.failed,
              errorCode: outcome.errorCode,
              errorMessage: outcome.errorMessage,
            );
          }
          final outcome = await download!.run(
            [
              for (final item in items)
                RemoteDownloadItem(
                  entry: RemoteEntry(
                    path: item.remote,
                    isDirectory: false,
                    size: item.size,
                  ),
                  localPath: item.local,
                ),
            ],
            onFile: (item, ok) => onFile(byKey[item.entry.path]!, ok),
            onBytes: (item, done) => onBytes(byKey[item.entry.path]!, done),
          );
          return (
            done: outcome.done,
            failed: outcome.failed,
            errorCode: outcome.errorCode,
            errorMessage: outcome.errorMessage,
          );
        },
      );
    } finally {
      await _release(id);
    }
  }

  /// 本次实际上传清单 → 批次信息：局域网接收端在进度页显示成一条任务。
  static RemoteUploadBatch _uploadBatchFor(
    TransferTask task,
    List<RemoteUploadItem> items,
  ) => RemoteUploadBatch(
    id: task.id,
    label: task.label,
    totalFiles: items.length,
    totalBytes: items.fold<int>(
      0,
      (sum, item) => sum + (item.size > 0 ? item.size : 0),
    ),
    targetDir: PathUtils.normalize(task.targetDir),
  );

  // -------------------------------------------------------------------------
  // 局域网接收任务（发送端推过来，进度页只展示）
  // -------------------------------------------------------------------------

  void _applyLanIncoming(LanIncomingEvent event) {
    switch (event.type) {
      case LanIncomingEventType.started:
        _startIncoming(event);
      case LanIncomingEventType.fileStarted:
        _incomingFileStarted(event);
      case LanIncomingEventType.fileProgress:
        _incomingFileProgress(event);
      case LanIncomingEventType.fileCompleted:
        _incomingFileCompleted(event);
      case LanIncomingEventType.fileFailed:
        _incomingFileFailed(event);
      case LanIncomingEventType.paused:
        _incomingPaused(event);
      case LanIncomingEventType.resumed:
        _incomingResumed(event);
      case LanIncomingEventType.finished:
        _finishIncoming(event);
    }
  }

  void _startIncoming(LanIncomingEvent event) {
    final id = event.taskId;
    final aggregator = ProgressAggregator()..setPhase(RunPhase.transfer);
    aggregator.begin(
      phase: RunPhase.transfer,
      files: event.totalFiles,
      bytes: event.totalBytes,
    );
    final files = TransferFileProgress([]);
    final incoming = _IncomingTransfer(
      id: id,
      aggregator: aggregator,
      files: files,
      totalFiles: event.totalFiles,
      totalBytes: event.totalBytes,
    );
    _incoming[id] = incoming;
    final task = TransferTask(
      id: id,
      label: _incomingLabel(event.senderAlias, event.label),
      kind: TransferTaskKind.download,
      remoteId: '',
      targetDir: event.rootPath,
      status: TransferTaskStatus.running,
      startedAt: event.time.toUtc(),
      totalFiles: event.totalFiles,
      totalBytes: event.totalBytes,
      incoming: true,
    );
    _publish(
      tasks: [
        task,
        for (final value in state.tasks)
          if (value.id != id) value,
      ],
      files: {...state.files, id: files},
    );
    _publishProgress(id, aggregator.snapshot());
    _scheduleItemSave(id, immediate: true);
    unawaited(_persist());
    AppLogger.instance.info('transfer', 'lan.receive.start', {
      'id': id,
      'label': task.label,
      'files': event.totalFiles,
      'bytes': event.totalBytes,
    });
  }

  static String _incomingLabel(String senderAlias, String label) {
    final sender = senderAlias.trim();
    final name = label.trim();
    if (sender.isEmpty) return name.isEmpty ? 'LAN' : name;
    if (name.isEmpty) return sender;
    return '$sender · $name';
  }

  void _incomingFileStarted(LanIncomingEvent event) {
    final incoming = _incoming[event.taskId];
    if (incoming == null) return;
    final key = event.path;
    final existing = incoming.itemsByKey[key];
    if (existing == null) {
      final item = TransferPlanItem(
        local: event.localPath.isEmpty ? event.path : event.localPath,
        remote: event.path,
        size: event.size,
      );
      incoming.itemsByKey[key] = item;
      incoming.files.items.add(item);
      incoming.files.inFlight[key] = event.doneBytes.clamp(0, event.size);
    } else if (existing.size != event.size) {
      final replacement = TransferPlanItem(
        local: event.localPath.isEmpty ? existing.local : event.localPath,
        remote: existing.remote,
        size: event.size,
      );
      final index = incoming.files.items.indexOf(existing);
      if (index >= 0) incoming.files.items[index] = replacement;
      incoming.itemsByKey[key] = replacement;
    }
    incoming.files
      ..done.remove(key)
      ..failed.remove(key)
      ..inFlight[key] = event.doneBytes.clamp(0, event.size);
    incoming
      ..totalFiles = event.totalFiles > 0
          ? event.totalFiles
          : incoming.totalFiles
      ..totalBytes = event.totalBytes > 0
          ? event.totalBytes
          : incoming.totalBytes;
    _syncIncoming(incoming);
    _publish(files: {...state.files, incoming.id: incoming.files});
    _publishProgress(incoming.id, incoming.aggregator.snapshot());
    _scheduleItemSave(incoming.id);
  }

  void _incomingFileProgress(LanIncomingEvent event) {
    final incoming = _incoming[event.taskId];
    if (incoming == null) return;
    final file = incoming.itemsByKey[event.path];
    if (file == null) return;
    incoming.files.inFlight[event.path] = event.doneBytes.clamp(0, file.size);
    _syncIncoming(incoming);
    _publishProgress(incoming.id, incoming.aggregator.snapshot());
  }

  void _incomingFileCompleted(LanIncomingEvent event) {
    final incoming = _incoming[event.taskId];
    if (incoming == null) return;
    final key = event.path;
    if (!incoming.itemsByKey.containsKey(key)) {
      final item = TransferPlanItem(
        local: event.localPath.isEmpty ? event.path : event.localPath,
        remote: event.path,
        size: event.size,
      );
      incoming.itemsByKey[key] = item;
      incoming.files.items.add(item);
      _publish(files: {...state.files, incoming.id: incoming.files});
    }
    incoming.files
      ..inFlight.remove(key)
      ..failed.remove(key)
      ..done.add(key);
    _syncIncoming(incoming);
    _publishProgress(incoming.id, incoming.aggregator.snapshot());
    _scheduleItemSave(incoming.id);
  }

  void _incomingFileFailed(LanIncomingEvent event) {
    final incoming = _incoming[event.taskId];
    if (incoming == null) return;
    final key = event.path;
    incoming.files
      ..inFlight.remove(key)
      ..done.remove(key)
      ..failed.add(key);
    _syncIncoming(incoming);
    _publishProgress(incoming.id, incoming.aggregator.snapshot());
    _scheduleItemSave(incoming.id);
  }

  void _incomingPaused(LanIncomingEvent event) {
    final incoming = _incoming[event.taskId];
    if (incoming == null) return;
    if (event.totalFiles > 0) incoming.totalFiles = event.totalFiles;
    if (event.totalBytes > 0) incoming.totalBytes = event.totalBytes;
    _syncIncoming(incoming);
    final snapshot = incoming.aggregator.snapshot();
    _patch(
      event.taskId,
      (task) => task.copyWith(
        status: TransferTaskStatus.paused,
        finishedAt: event.time.toUtc(),
        totalFiles: incoming.totalFiles,
        doneFiles: snapshot.doneFiles,
        failedFiles: snapshot.failedFiles,
        totalBytes: incoming.totalBytes,
        doneBytes: snapshot.doneBytes,
        clearError: true,
        clearErrorMessage: true,
      ),
    );
    _publishProgress(incoming.id, snapshot);
    _scheduleItemSave(event.taskId, immediate: true);
    unawaited(_persist());
    AppLogger.instance.info('transfer', 'lan.receive.pause', {
      'id': event.taskId,
    });
  }

  void _incomingResumed(LanIncomingEvent event) {
    final incoming = _incoming[event.taskId];
    if (incoming == null) return;
    if (event.totalFiles > 0) incoming.totalFiles = event.totalFiles;
    if (event.totalBytes > 0) incoming.totalBytes = event.totalBytes;
    _syncIncoming(incoming);
    final snapshot = incoming.aggregator.snapshot();
    _patch(
      event.taskId,
      (task) => task.copyWith(
        status: TransferTaskStatus.running,
        clearFinishedAt: true,
        totalFiles: incoming.totalFiles,
        doneFiles: snapshot.doneFiles,
        failedFiles: snapshot.failedFiles,
        totalBytes: incoming.totalBytes,
        doneBytes: snapshot.doneBytes,
        clearError: true,
        clearErrorMessage: true,
      ),
    );
    _publishProgress(incoming.id, snapshot);
    _scheduleItemSave(event.taskId, immediate: true);
    unawaited(_persist());
    AppLogger.instance.info('transfer', 'lan.receive.resume', {
      'id': event.taskId,
    });
  }

  void _finishIncoming(LanIncomingEvent event) {
    final id = event.taskId;
    _incoming.remove(id);
    final status = event.status ?? TransferTaskStatus.failed;
    if (_find(id) == null) return;
    _patch(
      id,
      (task) => task.copyWith(
        status: status,
        finishedAt: event.time.toUtc(),
        totalFiles: event.totalFiles,
        doneFiles: event.doneFiles,
        failedFiles: event.failedFiles,
        totalBytes: event.totalBytes,
        doneBytes: event.doneBytes,
        plan: const [],
        errorCode: event.errorCode,
        errorMessage: event.errorMessage,
        clearError: event.errorCode == null,
        clearErrorMessage:
            event.errorCode == null || event.errorMessage == null,
      ),
    );
    _publishProgress(id, null);
    _scheduleItemSave(id, immediate: true);
    unawaited(_persist());
    AppLogger.instance.info('transfer', 'lan.receive.finish', {
      'id': id,
      'status': status.name,
      'done': event.doneFiles,
      'failed': event.failedFiles,
      'error': event.errorCode ?? '',
    });
  }

  /// 按已完成 / 在途文件重算接收聚合器，保证重试时计数不重复。
  void _syncIncoming(_IncomingTransfer incoming) {
    final completedBytes = incoming.completedBytes;
    final inflightBytes = incoming.files.inFlight.values.fold<int>(
      0,
      (sum, value) => sum + value,
    );
    incoming.aggregator
      ..totalFiles = incoming.totalFiles
      ..totalBytes = incoming.totalBytes
      ..doneFiles = incoming.files.done.length
      ..failedFiles = incoming.files.failed.length;
    incoming.aggregator.setDoneBytes(completedBytes + inflightBytes);
  }

  /// 建记录、进列表、落盘——两个方向共用的开头。
  Future<TransferTask> _enqueue({
    required TransferTaskKind kind,
    required String label,
    required String targetDir,
    required RemoteConfig remote,
  }) async {
    await _ready;
    final prefix = kind == TransferTaskKind.upload ? 'up' : 'dl';
    final task = TransferTask(
      id: '$prefix-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}',
      label: label,
      kind: kind,
      remoteId: remote.id,
      targetDir: targetDir,
      status: TransferTaskStatus.running,
      startedAt: DateTime.now().toUtc(),
    );
    _publish(tasks: [task, ...state.tasks]);
    await _persist();
    AppLogger.instance.info('transfer', 'start', {
      'id': task.id,
      'kind': kind.name,
      'remote': remote.name,
      'target': targetDir,
    });
    return task;
  }

  /// 取消一条还在跑的传输：置标记 + 断掉在途连接。
  ///
  /// 已经暂停的那条：取消等于「不要了」，计划一起清掉，不会再出现在「继续」里。
  void cancel(String id) {
    final running = _running[id];
    if (running == null) {
      final task = _find(id);
      if (task != null && task.queued) {
        // 还在排队：直接从导出队列摘掉并记成已取消，不产生任何下载。
        _exportQueue.remove(id);
        unawaited(
          _finish(
            id,
            TransferTaskStatus.cancelled,
            'run.cancelled',
          ).then((_) => _notifyExportSettled(id)),
        );
        return;
      }
      if (task != null && task.paused) {
        // 暂停时下载的 .partial 留着等「继续」；既然点了取消，半成品别留在
        // 用户目录里（上传的服务端分块目录由服务层下次上传时覆盖/清理）。
        if (!task.isUpload) {
          unawaited(_discardPausedDownloadPartials(task.plan));
        }
        unawaited(
          _notifyTaskBatchState(task, RemoteUploadBatchState.cancelled),
        );
        unawaited(
          _finish(
            id,
            TransferTaskStatus.cancelled,
            'run.cancelled',
          ).then((_) => _notifyExportSettled(id)),
        );
      }
      return;
    }
    if (running.stopped && !running.pausing) return;
    running.stopped = true;
    running.pausing = false;
    _notifyRunningBatchState(running, id, RemoteUploadBatchState.cancelled);
    _abort(running);
    _publish(
      cancelling: {...state.cancelling, id},
      pausing: {...state.pausing}..remove(id),
    );
    AppLogger.instance.info('transfer', 'cancel', {'id': id});
  }

  /// 取消已暂停的下载：plan 里还没传完的文件，`.partial` / 分段残留一并清掉。
  Future<void> _discardPausedDownloadPartials(
    List<TransferPlanItem> plan,
  ) async {
    try {
      for (final item in plan) {
        await discardDownloadPartials(item.local);
      }
    } on Object catch (error) {
      AppLogger.instance.warn('transfer', 'items.discardPartialsFailed', {
        'message': '$error',
      });
    }
  }

  /// 暂停一条还在跑的传输：断连收尾，记下「还剩哪些文件」等用户点继续。
  ///
  /// 例外：还在定计划（列举 / stat）时不能暂停。计划实现被叫停会提前收手，
  /// 返回的清单缺了后面还没列到的部分；拿它当剩余计划继续，那些文件永远
  /// 不会被传，而任务还会以成功收尾。所以这期间的暂停按取消处理。
  void pause(String id) {
    final running = _running[id];
    if (running == null || running.stopped) return;
    running.stopped = true;
    final resumable = !running.planning;
    running.pausing = resumable;
    _notifyRunningBatchState(
      running,
      id,
      resumable
          ? RemoteUploadBatchState.paused
          : RemoteUploadBatchState.cancelled,
    );
    _abort(running);
    if (resumable) {
      _publish(
        pausing: {...state.pausing, id},
        cancelling: {...state.cancelling}..remove(id),
      );
    } else {
      _publish(
        cancelling: {...state.cancelling, id},
        pausing: {...state.pausing}..remove(id),
      );
    }
    AppLogger.instance.info(
      'transfer',
      resumable ? 'pause' : 'pause.duringPlan',
      {'id': id},
    );
  }

  /// 取消全部在跑的传输（Android 通知上的「取消」按钮）。
  void cancelAll() {
    for (final id in _running.keys.toList()) {
      cancel(id);
    }
  }

  /// 进度页「清空」：丢掉已结束的传输记录并落盘。
  ///
  /// 还在跑的、已经暂停的都留着——那不是「记录」，是一条还没跑完的任务；
  /// 清空顺手把它掐掉只会让人以为点了删除把文件也删了。
  Future<void> clearFinished() async {
    await _ready;
    final keep = [
      for (final task in state.tasks)
        if (task.active || task.paused || task.queued) task,
    ];
    if (keep.length == state.tasks.length) return;
    // 明细跟着记录一起丢，别留一条谁都看不到的整份清单占内存 / 磁盘。
    final keepIds = {for (final task in keep) task.id};
    final removed = [
      for (final task in state.tasks)
        if (!keepIds.contains(task.id)) task.id,
    ];
    for (final id in removed) {
      _itemSaveTimers.remove(id)?.cancel();
    }
    _publish(
      tasks: keep,
      files: {
        for (final entry in state.files.entries)
          if (keepIds.contains(entry.key)) entry.key: entry.value,
      },
    );
    await _persist();
    unawaited(_removeItems(removed));
  }

  /// 删掉这些任务的明细文件（清空记录时用）。
  Future<void> _removeItems(List<String> taskIds) async {
    if (taskIds.isEmpty) return;
    try {
      final store = await ref.read(transferItemStoreProvider.future);
      await store.remove(taskIds);
    } on Object catch (error) {
      AppLogger.instance.warn('transfer', 'items.removeFailed', {
        'message': '$error',
      });
    }
  }

  /// 跑一批传输：先定计划（列举 / stat），再逐项传，最后定性收尾。
  ///
  /// 暂停与取消都会让 [plan]/[run] 提前返回；收尾按 [running] 的意图落状态：
  /// 暂停保留剩余计划（继续时接着跑），取消直接丢掉。计划阶段被打断时清单不
  /// 完整，[pause] 已经把这次停止降级成取消，这里不会留下一份缺文件的计划。
  Future<void> _execute(
    TransferTask task,
    _RunningTransfer running, {
    required Future<List<TransferPlanItem>> Function() plan,
    required Future<_Outcome> Function(
      List<TransferPlanItem> items,
      void Function(TransferPlanItem item, bool ok) onFile,
      void Function(TransferPlanItem item, int doneBytes) onBytes,
    )
    run,
    int baseDoneFiles = 0,
    int baseDoneBytes = 0,
  }) async {
    var items = const <TransferPlanItem>[];
    final completed = <String>{};
    _ProgressPump? pump;
    try {
      running.planning = true;
      try {
        items = await plan();
      } finally {
        running.planning = false;
      }
      if (running.stopped) {
        await _finishStopped(
          task,
          running,
          remaining: items,
          doneFiles: baseDoneFiles,
          doneBytes: baseDoneBytes,
          interruptedBytes: 0,
          totalFiles: baseDoneFiles + items.length,
          totalBytes: baseDoneBytes + _sumAllBytes(items),
        );
        return;
      }
      // 续跑时先把上次落盘的整份清单读回来：只拿剩下的计划建明细的话，
      // 已经传完的文件会被打回「未完成」。
      await ensureFiles(task.id);
      final activePump = _begin(
        task.id,
        items: items,
        files: baseDoneFiles + items.length,
        bytes: baseDoneBytes + _sumAllBytes(items),
        doneFiles: baseDoneFiles,
        doneBytes: baseDoneBytes,
      );
      pump = activePump;
      final outcome = await run(items, (item, ok) {
        if (ok) {
          completed.add(item.key);
          activePump.fileDone(item.key, item.size);
        } else {
          activePump.fileFailed(item.key);
        }
      }, (item, done) => activePump.bytes(item.key, done));
      if (running.stopped) {
        // 暂停要把「在途文件已传的那部分」也记下来：只记已完成的文件会让
        // 进度条从 21% 掉回 0%，看起来像进度丢了（实际 .partial / 已上传块
        // 都还在，继续时就从这里接着走）。
        final snapshot = activePump.aggregator.snapshot();
        final completedBytes = _sumDoneBytes(completed, items);
        await _finishStopped(
          task,
          running,
          remaining: [
            for (final item in items)
              if (!completed.contains(item.key)) item,
          ],
          doneFiles: snapshot.doneFiles,
          doneBytes: snapshot.doneBytes,
          // 在途文件已经传了多少：只用来判断「继续会不会从 0 重来」。
          interruptedBytes: snapshot.doneBytes - baseDoneBytes - completedBytes,
          totalFiles: baseDoneFiles + items.length,
          totalBytes: baseDoneBytes + _sumAllBytes(items),
        );
        return;
      }
      await _settle(
        task.id,
        pump,
        outcome.done,
        outcome.failed,
        outcome.errorCode,
        outcome.errorMessage,
      );
    } on Object catch (error, stack) {
      if (running.stopped) {
        final snapshot = pump?.aggregator.snapshot();
        final doneBytes =
            snapshot?.doneBytes ??
            baseDoneBytes + _sumDoneBytes(completed, items);
        await _finishStopped(
          task,
          running,
          remaining: [
            for (final item in items)
              if (!completed.contains(item.key)) item,
          ],
          doneFiles: snapshot?.doneFiles ?? baseDoneFiles + completed.length,
          doneBytes: doneBytes,
          interruptedBytes:
              doneBytes - baseDoneBytes - _sumDoneBytes(completed, items),
          totalFiles: baseDoneFiles + items.length,
          totalBytes: baseDoneBytes + _sumAllBytes(items),
        );
        return;
      }
      AppLogger.instance.exception('transfer', 'run.failed', error, stack, {
        'id': task.id,
        'target': task.targetDir,
      });
      // 兜底的异常同样把完整描述留下来：弹框要能显示服务端返回了什么。
      final code = error is AppError
          ? (error.code ?? 'remote.failed')
          : 'remote.failed';
      final message = error is AppError ? error.message : '$error';
      await _finish(
        task.id,
        TransferTaskStatus.failed,
        code,
        errorMessage: message,
      );
    }
  }

  static int _sumAllBytes(List<TransferPlanItem> items) =>
      items.fold<int>(0, (sum, item) => sum + item.size);

  /// 已完成项的字节数（按 key 在整批里找回对应的大小）。
  static int _sumDoneBytes(Set<String> keys, List<TransferPlanItem> items) =>
      items
          .where((item) => keys.contains(item.key))
          .fold<int>(0, (sum, item) => sum + item.size);

  /// 被暂停 / 取消打断时的收尾。
  Future<void> _finishStopped(
    TransferTask task,
    _RunningTransfer running, {
    required List<TransferPlanItem> remaining,
    required int doneFiles,
    required int doneBytes,
    required int interruptedBytes,
    required int totalFiles,
    required int totalBytes,
  }) async {
    // 没有剩余项就没什么可「继续」的：当成取消，别留一条点不动的暂停记录。
    final paused = running.pausing && remaining.isNotEmpty;
    // 暂停阶段可能先报了 paused，收尾时发现没剩项会降级成取消：补一条更正。
    _notifyRunningBatchState(
      running,
      task.id,
      paused ? RemoteUploadBatchState.paused : RemoteUploadBatchState.cancelled,
    );
    // 上传暂停后继续一定从头传：WebDAV 的 PUT 没有可用的断点续传语义，
    // 已传的字节在远端只是一个被覆盖的半成品。界面要提前说清楚。
    final resumeFromStart = paused && task.isUpload && interruptedBytes > 0;
    _patch(
      task.id,
      (value) => value.copyWith(
        status: paused
            ? TransferTaskStatus.paused
            : TransferTaskStatus.cancelled,
        finishedAt: DateTime.now().toUtc(),
        totalFiles: totalFiles,
        totalBytes: totalBytes,
        doneFiles: doneFiles,
        doneBytes: doneBytes,
        // 暂停留计划给「继续」；取消就是不要了，计划一并清掉。
        plan: paused ? remaining : const [],
        errorCode: paused ? null : 'run.cancelled',
        clearError: paused,
        clearErrorMessage: true,
        resumeFromStart: resumeFromStart,
      ),
    );
    AppLogger.instance.info('transfer', paused ? 'paused' : 'stopped', {
      'id': task.id,
      'done': doneFiles,
      'remaining': remaining.length,
      'interruptedBytes': interruptedBytes,
      'resumeFromStart': resumeFromStart,
    });
    _clearStopFlags(task.id);
    await _persist();
    await _flushItems(task.id);
  }

  /// 建进度聚合器并把它挂到这一条任务上，返回按文件/字节驱动的泵。
  ///
  /// 下载 / 上传都记一份逐文件明细：条数多但只是一串路径与整数，落盘拆在
  /// 单独文件里，下载也按更长的节拍写。
  _ProgressPump _begin(
    String taskId, {
    required List<TransferPlanItem> items,
    required int files,
    required int bytes,
    int doneFiles = 0,
    int doneBytes = 0,
  }) {
    final aggregator = ProgressAggregator()..setPhase(RunPhase.transfer);
    aggregator.begin(phase: RunPhase.transfer, files: files, bytes: bytes);
    // 续跑：已完成的计数从记录里带过来，进度条不会从 0 重新长。
    aggregator.doneFiles = doneFiles;
    aggregator.doneBytes = doneBytes;
    // 整份文件清单只在第一次建计划时记下：续跑传的是剩下的项，沿用第一次的
    // 那一份才知道哪些文件已经传完了。
    var fileProgress = state.files[taskId];
    if (fileProgress == null) {
      fileProgress = TransferFileProgress(items);
      _publish(files: {...state.files, taskId: fileProgress});
      // 刚列好清单先写一次：之后万一进程被杀，也知道这条任务本来要传哪些。
      _scheduleItemSave(taskId, immediate: true);
    }
    _patch(
      taskId,
      (value) => value.copyWith(
        totalFiles: files,
        totalBytes: bytes,
        doneFiles: doneFiles,
        doneBytes: doneBytes,
        // 开始跑了就不再是「暂停待继续」的状态。
        resumeFromStart: false,
      ),
    );
    _publishProgress(taskId, aggregator.snapshot());
    final pump = _ProgressPump(
      aggregator,
      (snapshot) => _publishProgress(taskId, snapshot),
      files: fileProgress,
      doneBytes: doneBytes,
      interval: () => _publishInterval,
      onFilesChanged: () => _scheduleItemSave(taskId),
    );
    _pumps[taskId] = pump;
    return pump;
  }

  /// 一批传完：按「取消 / 全成 / 全败 / 部分」定性并收尾。
  Future<void> _settle(
    String taskId,
    _ProgressPump pump,
    int done,
    int failed,
    String? errorCode,
    String? errorMessage,
  ) async {
    final status = switch (errorCode) {
      'run.cancelled' => TransferTaskStatus.cancelled,
      _ when failed == 0 => TransferTaskStatus.success,
      _ when done == 0 => TransferTaskStatus.failed,
      _ => TransferTaskStatus.partial,
    };
    await _finish(
      taskId,
      status,
      errorCode,
      errorMessage: errorMessage,
      progress: pump.aggregator.snapshot(),
    );
  }

  /// 收尾清理：摘掉运行态、关通知、清实时进度、落盘。
  Future<void> _release(String taskId) async {
    _running.remove(taskId);
    _pumps.remove(taskId);
    // 已经停了：在途标记要清掉，否则弹框里那个文件会一直显示「上传中」。
    state.files[taskId]?.stopInFlight();
    _clearStopFlags(taskId);
    await _foregroundEnd();
    _publishProgress(taskId, null);
    await _persist();
    // 拖出导出任务：终态后回调调用方补投递，并推进导出队列。
    if (_exportTaskIds.contains(taskId)) {
      _notifyExportSettled(taskId);
    }
  }

  void _clearStopFlags(String taskId) {
    if (!state.cancelling.contains(taskId) && !state.pausing.contains(taskId)) {
      return;
    }
    _publish(
      cancelling: {...state.cancelling}..remove(taskId),
      pausing: {...state.pausing}..remove(taskId),
    );
  }

  Future<void> _finish(
    String id,
    TransferTaskStatus status,
    String? errorCode, {
    String? errorMessage,
    RunProgress? progress,
  }) async {
    _patch(
      id,
      (value) => value.copyWith(
        status: status,
        finishedAt: DateTime.now().toUtc(),
        doneFiles: progress?.doneFiles,
        failedFiles: progress?.failedFiles,
        doneBytes: progress?.doneBytes,
        // 跑完就别再留着计划：几万条路径没必要跟着 tasks.json 一起躺在磁盘上；
        // 逐文件明细另存 items/<id>.json，弹框还能翻。
        plan: const [],
        errorCode: errorCode,
        errorMessage: errorMessage,
        clearError: errorCode == null,
        clearErrorMessage: errorCode == null || errorMessage == null,
        resumeFromStart: false,
      ),
    );
    AppLogger.instance.info('transfer', 'finish', {
      'id': id,
      'status': status.name,
      'error': errorCode ?? '',
      // 完整错误描述：和弹框里看到的是同一份，日志与界面能对上。
      'message': errorMessage ?? '',
    });
    _clearStopFlags(id);
    await _persist();
    await _flushItems(id);
  }

  void _patch(String id, TransferTask Function(TransferTask task) change) {
    final tasks = <TransferTask>[];
    var changed = false;
    for (final task in state.tasks) {
      if (task.id == id) {
        changed = true;
        tasks.add(change(task));
      } else {
        tasks.add(task);
      }
    }
    if (!changed) return;
    _publish(tasks: tasks);
    _updateForeground();
  }

  TransferTask? _find(String id) {
    for (final task in state.tasks) {
      if (task.id == id) return task;
    }
    return null;
  }

  void _abort(_RunningTransfer running) {
    final service = running.service;
    if (service is RemoteTransferAbort) {
      (service as RemoteTransferAbort).abortTransfers();
    }
  }

  /// 局域网上传：把暂停 / 取消 / 继续同步给接收端进度页。
  void _notifyRunningBatchState(
    _RunningTransfer running,
    String taskId,
    RemoteUploadBatchState state,
  ) {
    final remote = running.remote;
    if (remote == null || remote.kind != RemoteKind.lan) return;
    if (running.batchStateNotified == state) return;
    running.batchStateNotified = state;
    unawaited(_sendBatchState(running.service, remote, taskId, state));
  }

  Future<void> _sendBatchState(
    RemoteService service,
    RemoteConfig remote,
    String taskId,
    RemoteUploadBatchState state,
  ) async {
    final control = service is RemoteUploadBatchControl
        ? service as RemoteUploadBatchControl
        : null;
    if (control == null) return;
    try {
      await control.setUploadBatchState(remote, taskId, state);
    } on Object catch (error) {
      AppLogger.instance.debug('transfer', 'batchState.syncFailed', {
        'id': taskId,
        'state': state.name,
        'error': '$error',
      });
    }
  }

  /// 没有在跑记录时（取消已暂停的任务）按任务记录找远端再同步状态。
  Future<void> _notifyTaskBatchState(
    TransferTask task,
    RemoteUploadBatchState state,
  ) async {
    if (!task.isUpload) return;
    try {
      final remote = await ref
          .read(remoteRepositoryProvider)
          .findById(task.remoteId);
      if (remote == null || remote.kind != RemoteKind.lan) return;
      await _sendBatchState(
        ref.read(remoteServiceProvider),
        remote,
        task.id,
        state,
      );
    } on Object catch (error) {
      AppLogger.instance.debug('transfer', 'batchState.syncFailed', {
        'id': task.id,
        'state': state.name,
        'error': '$error',
      });
    }
  }

  void _publishProgress(String id, RunProgress? progress) {
    final next = {...state.progress};
    if (progress == null) {
      next.remove(id);
    } else {
      next[id] = progress;
    }
    _publish(progress: next);
    _updateForeground();
  }

  void _publish({
    List<TransferTask>? tasks,
    Map<String, RunProgress>? progress,
    Map<String, TransferFileProgress>? files,
    Set<String>? cancelling,
    Set<String>? pausing,
    bool? loaded,
  }) {
    if (_disposed) return;
    state = state.copyWith(
      tasks: tasks,
      progress: progress,
      files: files,
      cancelling: cancelling == null ? null : {...cancelling},
      pausing: pausing == null ? null : {...pausing},
      loaded: loaded,
    );
  }

  /// 按需读回一条任务的逐文件明细（弹框打开 / 续跑之前）。
  ///
  /// 已经有一份就原样返回；磁盘上没有就返回 null（旧记录、或清单压根没存
  /// 下来）。读回来的明细不会带「在途」标记——重启后那条任务已经停了。
  Future<TransferFileProgress?> ensureFiles(String taskId) async {
    final existing = state.files[taskId];
    if (existing != null) return existing;
    try {
      final store = await ref.read(transferItemStoreProvider.future);
      final loaded = await store.load(taskId);
      if (loaded == null || _disposed) return loaded;
      // 等盘的这会儿可能已经有人建了一份（比如任务刚好开始）：优先用内存的。
      final current = state.files[taskId];
      if (current != null) return current;
      _publish(files: {...state.files, taskId: loaded});
      return loaded;
    } on Object catch (error) {
      AppLogger.instance.warn('transfer', 'items.loadFailed', {
        'id': taskId,
        'message': '$error',
      });
      return null;
    }
  }

  /// 安排一次明细写盘。同一任务已经有定时器就不再重启：文件再多，写盘频率
  /// 也只由「第一次变更」后的一个节拍决定。
  ///
  /// [immediate] 用于刚列好清单 / 收尾：这两种时候不能等防抖。
  void _scheduleItemSave(String taskId, {bool immediate = false}) {
    if (immediate) {
      _itemSaveTimers.remove(taskId)?.cancel();
      unawaited(_saveItems(taskId));
      return;
    }
    if (_itemSaveTimers.containsKey(taskId)) return;
    final upload = _find(taskId)?.isUpload ?? true;
    _itemSaveTimers[taskId] = Timer(
      upload ? const Duration(seconds: 2) : const Duration(seconds: 20),
      () {
        _itemSaveTimers.remove(taskId);
        unawaited(_saveItems(taskId));
      },
    );
  }

  Future<void> _saveItems(String taskId) {
    final previous = _itemWrites[taskId] ?? Future<void>.value();
    late final Future<void> next;
    next = previous.then((_) => _writeItems(taskId)).whenComplete(() {
      if (identical(_itemWrites[taskId], next)) _itemWrites.remove(taskId);
    });
    _itemWrites[taskId] = next;
    return next;
  }

  Future<void> _writeItems(String taskId) async {
    final progress = state.files[taskId];
    if (progress == null) return;
    try {
      final store = await ref.read(transferItemStoreProvider.future);
      await store.save(taskId, progress);
    } on Object catch (error) {
      AppLogger.instance.warn('transfer', 'items.saveFailed', {
        'id': taskId,
        'message': '$error',
      });
    }
  }

  /// 收尾 / 暂停：定时器还没到点也要立刻写一次。
  Future<void> _flushItems(String taskId) async {
    _itemSaveTimers.remove(taskId)?.cancel();
    await _saveItems(taskId);
  }

  Future<void> _persist() async {
    try {
      final store = await ref.read(transferTaskStoreProvider.future);
      await store.save(state.tasks);
    } on Object catch (error) {
      AppLogger.instance.warn('transfer', 'tasks.saveFailed', {
        'message': '$error',
      });
    }
  }

  /// Android 前台通知：多条传输共享一个通知，按引用计数开关。
  Future<void> _foregroundBegin(String label) async {
    if (_foregroundRefs++ > 0) return;
    _foreground.onCancel(cancelAll);
    await _foreground.start(taskName: label);
  }

  Future<void> _foregroundEnd() async {
    if (--_foregroundRefs > 0) return;
    _foregroundRefs = 0;
    _foreground.onCancel(null);
    await _foreground.stop();
  }

  void _updateForeground() {
    final running = [
      for (final task in state.tasks)
        if (task.active) task,
    ];
    if (running.isEmpty) return;
    final done = running.fold<int>(0, (sum, task) => sum + task.doneFiles);
    final total = running.fold<int>(0, (sum, task) => sum + task.totalFiles);
    if (total <= 0) return;
    unawaited(_foreground.update(done: done, total: total));
  }
}

/// 接收端正在收的一条局域网任务：聚合器 + 逐文件明细。
class _IncomingTransfer {
  _IncomingTransfer({
    required this.id,
    required this.aggregator,
    required this.files,
    required this.totalFiles,
    required this.totalBytes,
  });

  final String id;
  final ProgressAggregator aggregator;
  final TransferFileProgress files;
  int totalFiles;
  int totalBytes;
  final Map<String, TransferPlanItem> itemsByKey = {};

  int get completedBytes => files.items
      .where((item) => files.done.contains(item.key))
      .fold<int>(0, (sum, item) => sum + item.size);
}

/// 把「每个文件的累计字节」汇总成整体进度，并节流推给界面。
///
/// 传输层给的是「这个文件累计传到哪了」，多文件并发时不能简单累加增量：
/// 重试会让累计值回退，增量法会重复计数。这里按绝对值收口（见
/// [ProgressAggregator.setDoneBytes]），已完成的文件单独累加。
class _ProgressPump {
  _ProgressPump(
    this.aggregator,
    this._publish, {
    required this.files,
    int doneBytes = 0,
    required this.interval,
    this.onFilesChanged,
  }) : _completedBytes = doneBytes;

  final ProgressAggregator aggregator;
  final void Function(RunProgress snapshot) _publish;

  /// 逐文件明细：每个文件传完 / 正在传都在这里留一笔，给「文件列表」弹框看。
  final TransferFileProgress files;

  /// 文件状态变了（传完 / 失败）：让控制器安排一次明细写盘。
  final void Function()? onFilesChanged;

  /// 当前允许的发布节拍：与网速平滑窗口一致（5 秒）。
  final Duration Function() interval;

  /// 在途文件 → 已传字节。
  final Map<String, int> _inflight = {};

  /// 已完成的字节数（续跑时从记录里带过来）。
  int _completedBytes;
  DateTime _lastPublish = DateTime.fromMillisecondsSinceEpoch(0);

  void fileDone(String key, int size) {
    _inflight.remove(key);
    files
      ..done.add(key)
      ..inFlight.remove(key);
    _completedBytes += size;
    aggregator.fileDone();
    _sync();
    _publish(aggregator.snapshot());
    onFilesChanged?.call();
  }

  void fileFailed(String key) {
    _inflight.remove(key);
    files
      ..failed.add(key)
      ..inFlight.remove(key);
    aggregator.fileFailed();
    _sync();
    _publish(aggregator.snapshot());
    onFilesChanged?.call();
  }

  /// 字节回调可能很密：按当前节拍汇总一次再推给界面（默认 5 秒），
  /// 空档期由 [TransferTasksController.refreshProgress] 补刷。
  void bytes(String key, int done) {
    if (done <= 0) return;
    _inflight[key] = done;
    files.inFlight[key] = done;
    _sync();
    final now = DateTime.now();
    if (now.difference(_lastPublish) < interval()) {
      return;
    }
    _lastPublish = now;
    _publish(aggregator.snapshot());
  }

  void _sync() {
    aggregator.setDoneBytes(
      _completedBytes +
          _inflight.values.fold<int>(0, (sum, value) => sum + value),
    );
  }
}
