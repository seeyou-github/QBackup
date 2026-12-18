import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/format/byte_format.dart';
import '../../../core/widgets/app_alert.dart';
import '../../../domain/models/run_record.dart';
import '../../../domain/models/sync_direction.dart';
import '../../../domain/models/task.dart';
import '../../../domain/models/transfer_task.dart';
import '../../../domain/run/progress.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../application/run_controller.dart';
import '../application/task_queue_controller.dart';
import '../application/transfer_tasks_controller.dart';
import '../../compress_tasks/application/compress_task_runner.dart';
import 'run_detail_dialog.dart';
import 'run_labels.dart';
import 'transfer_detail_dialog.dart';

/// 历史记录的任务类型：左侧展示成标签，取代原来的绿色对勾。
enum _TaskType { compress, sync, upload, download }

_TaskType _taskTypeOf(Task task) {
  if (task.isCompress) return _TaskType.compress;
  return _taskTypeOfDirection(task.direction);
}

/// 队列项还没有 Task 在手（只记了模式与方向），按同样口径分类型。
_TaskType _taskTypeOfItem(TaskQueueItem item) =>
    item.isCompress ? _TaskType.compress : _taskTypeOfDirection(item.direction);

_TaskType _taskTypeOfDirection(SyncDirection direction) => switch (direction) {
  SyncDirection.localToRemoteSync ||
  SyncDirection.remoteToLocalSync => _TaskType.sync,
  SyncDirection.localToRemoteCopy => _TaskType.upload,
  SyncDirection.remoteToLocalCopy => _TaskType.download,
};

class ProgressPage extends ConsumerStatefulWidget {
  const ProgressPage({super.key});

  @override
  ConsumerState<ProgressPage> createState() => _ProgressPageState();
}

class _ProgressPageState extends ConsumerState<ProgressPage> {
  /// 进度信息固定 5 秒刷新一次。
  ///
  /// 与展示的网速同窗口：1 秒窗口会被逐文件 PUT 的突发回调带偏，网速已经改用
  /// 5 秒平滑值，界面也按同一节拍更新，数字之间才互相对得上。
  static const _interval = Duration(seconds: 5);

  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    final tasks = ref.read(transferTasksProvider.notifier)
      ..setProgressPublishInterval(_interval);
    _ticker = Timer.periodic(_interval, (_) => tasks.refreshProgress());
    // 这里正处在 build 之前的 initState，直接改 provider 会触发
    // 「build 期间 markNeedsBuild」，放到帧后补刷一次，打开页面不用等一个周期。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) tasks.refreshProgress();
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 只订阅「顶部卡片还要不要显示」需要的几位：进度每变一次就整页重建的话，
    // 下面的历史列表、日志展开区都会被无谓地重画。各块自己按需订阅（见
    // _ActiveRun 的子组件），刷新范围才收得住。
    final active = ref.watch(
      runControllerProvider.select(
        (state) => (
          running: state.running,
          recordId: state.record?.id,
          status: state.record?.status,
          errorCode: state.errorCode,
        ),
      ),
    );
    final history = ref.watch(runHistoryProvider);
    final tasks = ref.watch(tasksProvider);
    // 排队中的任务：队首是正在跑（或已暂停）的那一个，其余按执行顺序排在
    // 下面——越靠后越晚执行。
    final queue = ref.watch(taskQueueProvider);
    final waiting = queue.waiting;
    // 压缩任务走自己的执行器（本地产出 zip），不占 runController；这里单独订阅
    // 它的运行态，好在进度页顶部也给它一张「正在跑」的卡片。
    final compressActive = ref.watch(
      compressTaskRunnerProvider.select(
        (state) => (
          running: state.running,
          paused: state.paused,
          taskId: state.taskId,
        ),
      ),
    );
    // 传输任务（下载 / 上传）只看列表本身：进度跳动只改各自的实时进度，
    // 不会换这份 list，所以整页不会跟着抖（行内的进度由 _TransferTile 自己订阅）。
    final transfers = ref.watch(
      transferTasksProvider.select((state) => state.tasks),
    );
    // 临时运行（远端页快速同步）不在任务表里，用运行控制器记下的显示名兜底。
    final taskNameOverrides = ref.watch(runTaskNameOverridesProvider);
    final taskNames = {
      ...taskNameOverrides,
      ...switch (tasks) {
        AsyncData(:final value) => {
          for (final task in value) task.id: task.name,
        },
        _ => <String, String>{},
      },
    };
    // 历史行左侧的类型标签 + 压缩任务按「压缩包」计数都用这一份：
    // 同步 / 上传 / 下载按任务方向分，压缩单独一类。
    final taskKinds = switch (tasks) {
      AsyncData(:final value) => {
        for (final task in value) task.id: _taskTypeOf(task),
      },
      _ => <String, _TaskType>{},
    };
    final records = history.asData?.value ?? const <RunRecord>[];

    // 传输任务和运行历史是同一个时间线：都按「结束（或开始）时间」倒序排，
    // 不再把传输单独置顶成一组。左侧统一挂任务类型标签。
    final entries = <({DateTime time, Widget widget})>[
      for (final record in records)
        (
          time: record.finishedAt ?? record.startedAt,
          widget: _HistoryTile(
            record: record,
            taskName: taskNames[record.taskId],
            type: taskKinds[record.taskId],
          ),
        ),
      for (final task in transfers)
        (time: task.displayTime, widget: _TransferTile(taskId: task.id)),
    ]..sort((a, b) => b.time.compareTo(a.time));

    // 跑完、结果只是「成功 / 已取消」、而且历史列表里已经有这条记录时，顶部
    // 那张卡片就不再显示：下面已经有一条一模一样的记录，再顶一张 100% 的进度
    // 条纯属重复。失败 / 部分完成 / 已中断仍要留着——失败原因和「补写清单」
    // 入口只在这张卡片上。
    final settled =
        !active.running &&
        (active.errorCode == null || active.errorCode == 'run.cancelled') &&
        (active.status == RunStatus.success ||
            active.status == RunStatus.cancelled);
    final duplicated =
        settled &&
        active.recordId != null &&
        records.any((record) => record.id == active.recordId);
    // 直连运行与压缩运行是两条链路，各自一张卡片；同时只可能有一条在跑
    // （点执行前两边都会挡并发）。
    final runCardVisible =
        !duplicated &&
        (active.running || active.recordId != null || active.errorCode != null);
    // 压缩卡片：跑着要显示，暂停了也要留着——「继续」按钮就在这张卡上。
    final compressCardVisible = compressActive.running || compressActive.paused;
    final hasActive = runCardVisible || compressCardVisible;

    // 没有正在进行的任务、也没有排队与历史记录时整页留白：空状态不摆文字提示。
    if (!hasActive && waiting.isEmpty && records.isEmpty && transfers.isEmpty) {
      return const Scaffold(backgroundColor: Colors.transparent);
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          if (compressCardVisible)
            const Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: EdgeInsets.all(16),
                child: _ActiveCompressRun(),
              ),
            ),
          if (compressCardVisible) const SizedBox(height: 24),
          if (runCardVisible)
            const Card(
              margin: EdgeInsets.zero,
              child: Padding(padding: EdgeInsets.all(16), child: _ActiveRun()),
            ),
          if (runCardVisible) const SizedBox(height: 24),
          if (waiting.isNotEmpty)
            const Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: EdgeInsets.all(16),
                child: _WaitingQueue(),
              ),
            ),
          if (waiting.isNotEmpty) const SizedBox(height: 24),
          for (final entry in entries) entry.widget,
        ],
      ),
    );
  }
}

/// 排队中的任务：按执行顺序从上到下排，最上面那条最先跑。
///
/// 每条只给名称、类型与「等待执行」；等不及了可以点「取消」把它从队列里摘掉
/// （还没开始跑，不产生运行记录）。
class _WaitingQueue extends ConsumerWidget {
  const _WaitingQueue();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final items = ref.watch(taskQueueProvider).waiting;
    if (items.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.queueTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        for (final item in items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                _TaskTypeTag(type: _taskTypeOfItem(item)),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    item.taskName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  l10n.queueWaiting,
                  key: Key('queue-waiting-${item.id}'),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                TextButton(
                  key: Key('queue-cancel-${item.id}'),
                  style: _tileButtonStyle,
                  onPressed: () => ref
                      .read(taskQueueProvider.notifier)
                      .cancelWaiting(item.id),
                  child: Text(l10n.cancel),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 压缩任务的「正在跑」卡片：整条任务的总进度，而不是某个压缩包自己的。
///
/// 压缩任务不经过 [RunController]（它在本地产出 zip、不传输），所以进度页要
/// 单独给它一张卡：阶段（比对 / 压缩）、总百分比、已处理项数、已产出字节，
/// 以及「暂停 / 继续 / 取消运行」。
class _ActiveCompressRun extends ConsumerWidget {
  const _ActiveCompressRun();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final state = ref.watch(compressTaskRunnerProvider);
    if (!state.visible) return const SizedBox.shrink();

    // 复用直连运行那套阶段文案：比对 = 扫描，执行 = 压缩。
    final phase = state.phase == CompressRunPhase.executing
        ? RunPhase.compress
        : RunPhase.scan;
    final percent = state.progress == null
        ? null
        : (state.progress! * 100).round();
    final queue = ref.read(taskQueueProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.progressRunningTitle(
                  state.taskName ?? '',
                  phaseLabel(l10n, phase),
                ),
                style: theme.textTheme.titleMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (state.pausing)
              Text(
                l10n.progressPausing,
                key: const Key('progress-compress-pausing'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else if (state.cancelling)
              Text(
                l10n.progressCancelling,
                key: const Key('progress-compress-cancelling'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else if (state.paused) ...[
              TextButton(
                key: const Key('progress-compress-resume'),
                onPressed: () => unawaited(queue.resumeActive()),
                child: Text(l10n.progressResume),
              ),
              // 暂停会占住队列、挡住后面的任务：不想继续时得能直接丢掉这一项。
              TextButton(
                key: const Key('progress-compress-discard'),
                onPressed: () => unawaited(queue.cancelActive()),
                child: Text(l10n.cancel),
              ),
            ] else ...[
              TextButton(
                key: const Key('progress-compress-pause'),
                onPressed: queue.pauseActive,
                child: Text(l10n.progressPause),
              ),
              TextButton(
                key: const Key('progress-compress-cancel'),
                onPressed: () => unawaited(queue.cancelActive()),
                child: Text(l10n.progressCancel),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: LinearProgressIndicator(
                key: const Key('progress-compress-bar'),
                value: state.progress,
              ),
            ),
            if (percent != null) ...[
              const SizedBox(width: 10),
              Text(
                l10n.progressPercent(percent),
                key: const Key('progress-compress-percent'),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            if (state.total > 0)
              Text(
                l10n.progressCompressItems(state.done, state.total),
                key: const Key('progress-compress-counts'),
                style: theme.textTheme.bodySmall,
              ),
            if (state.doneBytes > 0)
              Text(
                formatBytes(state.doneBytes),
                key: const Key('progress-compress-bytes'),
                style: theme.textTheme.bodySmall,
              ),
          ],
        ),
      ],
    );
  }
}

/// 传输行里的小按钮：三四个挤在一行，padding 收窄才排得下。
final ButtonStyle _tileButtonStyle = TextButton.styleFrom(
  padding: const EdgeInsets.symmetric(horizontal: 8),
  minimumSize: const Size(0, 28),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);

/// 一条传输任务（下载 / 上传）：左侧类型标签 + 名称/明细，右侧「结果 + 时间」
/// 两行；在跑时下面带进度与取消。和历史记录排在同一条时间线上，不再单独成组。
///
/// 传输没有日志下拉框：它的信息（文件数、大小、状态）都在这一行里，日志只会
/// 把用户的视线从进度上带走。
class _TransferTile extends ConsumerWidget {
  const _TransferTile({required this.taskId});

  final String taskId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    // 只盯这一条任务需要的那几位：定时刷新进度时，别的行不会跟着重建。
    final view = ref.watch(
      transferTasksProvider.select((state) {
        TransferTask? task;
        for (final value in state.tasks) {
          if (value.id == taskId) {
            task = value;
            break;
          }
        }
        return (
          task: task,
          progress: state.progress[taskId],
          cancelling: state.cancelling.contains(taskId),
          pausing: state.pausing.contains(taskId),
        );
      }),
    );
    final task = view.task;
    // 列表刚被删掉（理论上不会）：这一帧直接不占位。
    if (task == null) return const SizedBox.shrink();

    final progress = view.progress;
    final cancelling = view.cancelling;
    final pausing = view.pausing;
    final active = task.active;
    final status = _transferStatusColor(theme, task.status);
    final detail = _detail(l10n, task, progress);

    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 左侧统一是任务类型标签（和历史行对齐），状态看右边那行。
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: _TaskTypeTag(
                  type: task.isUpload ? _TaskType.upload : _TaskType.download,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      task.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // 右上方是「执行结果」，下面一行是结束（或开始）时间。
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    cancelling && active
                        ? l10n.progressCancelling
                        : pausing && active
                        ? l10n.progressPausing
                        : transferStatusLabel(
                            l10n,
                            task.status,
                            upload: task.isUpload,
                          ),
                    key: Key('transfer-status-$taskId'),
                    style: theme.textTheme.labelMedium?.copyWith(color: status),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    DateFormat('yyyy-MM-dd HH:mm')
                        .format(task.displayTime.toLocal()),
                    key: Key('transfer-time-$taskId'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (active) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: progress?.fraction ?? task.fraction,
                      minHeight: 4,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  l10n.progressPercent(
                    ((progress?.fraction ?? task.fraction) * 100).round(),
                  ),
                  style: theme.textTheme.labelSmall,
                ),
                // 局域网接收任务由发送端控制：接收端只展示进度，不提供停止/暂停。
                if (!task.incoming) ...[
                  const SizedBox(width: 4),
                  if (!cancelling && !pausing)
                    TextButton(
                      key: Key('transfer-pause-$taskId'),
                      style: _tileButtonStyle,
                      onPressed: () => ref
                          .read(transferTasksProvider.notifier)
                          .pause(taskId),
                      child: Text(l10n.progressPause),
                    ),
                  TextButton(
                    key: Key('transfer-cancel-$taskId'),
                    style: _tileButtonStyle,
                    onPressed: cancelling
                        ? null
                        : () => ref
                              .read(transferTasksProvider.notifier)
                              .cancel(taskId),
                    child: Text(l10n.cancel),
                  ),
                ],
              ],
            ),
          ],
          // 排队中（拖出导出任务串行执行）：只给取消入口，等前面的任务跑完自动开始。
          if (task.queued) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.queueWaiting,
                    key: Key('transfer-queued-$taskId'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (!task.incoming)
                  TextButton(
                    key: Key('transfer-cancel-$taskId'),
                    style: _tileButtonStyle,
                    onPressed: () =>
                        ref.read(transferTasksProvider.notifier).cancel(taskId),
                    child: Text(l10n.cancel),
                  ),
              ],
            ),
          ],
          // 暂停后：进度条换成「继续」——已完成的不重做，停在半路那个文件从头来。
          // 局域网接收任务也会同步发送端的暂停状态，但只展示进度、不提供按钮。
          if (task.paused) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: task.fraction,
                      minHeight: 4,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  l10n.progressPercent((task.fraction * 100).round()),
                  style: theme.textTheme.labelSmall,
                ),
                if (!task.incoming) ...[
                  const SizedBox(width: 4),
                  TextButton(
                    key: Key('transfer-resume-$taskId'),
                    style: _tileButtonStyle,
                    onPressed: () =>
                        ref.read(transferTasksProvider.notifier).resume(taskId),
                    child: Text(l10n.progressResume),
                  ),
                  // 暂停记录也要能直接丢掉：只能「继续」的话，用户想放弃这条任务
                  // 就得先把它跑起来再取消。控制器的暂停取消分支一直在这儿等着。
                  TextButton(
                    key: Key('transfer-cancel-$taskId'),
                    style: _tileButtonStyle,
                    onPressed: () =>
                        ref.read(transferTasksProvider.notifier).cancel(taskId),
                    child: Text(l10n.cancel),
                  ),
                ],
              ],
            ),
            // 服务器不支持分块时，暂停在 19MB 也只是「这次传到哪」，继续
            // 会从头重传；提前说清楚，别让人以为能接着传。
            if (!task.incoming && task.resumeFromStart) ...[
              const SizedBox(height: 4),
              Text(
                l10n.progressResumeRestarts,
                key: Key('transfer-resume-hint-$taskId'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
          if (!active &&
              task.status != TransferTaskStatus.cancelled &&
              task.errorCode != null) ...[
            const SizedBox(height: 4),
            Text(
              // 带上底层描述：只看 errorCode 不知道服务端到底回了什么；
              // 完整内容在失败弹框里可滚动、可复制。
              task.errorMessage?.trim().isNotEmpty ?? false
                  ? '${l10n.progressError(task.errorCode!)}\n${task.errorMessage!.trim()}'
                  : l10n.progressError(task.errorCode!),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          // 失败 / 部分完成：留一个「重试」入口，只重跑没传完的文件。
          if (!task.incoming &&
              !active &&
              !task.paused &&
              task.errorCode != null &&
              task.errorCode != 'run.cancelled' &&
              (task.status == TransferTaskStatus.failed ||
                  task.status == TransferTaskStatus.partial)) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: Key('transfer-retry-$taskId'),
                style: _tileButtonStyle,
                onPressed: () =>
                    ref.read(transferTasksProvider.notifier).retry(taskId),
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(l10n.retry),
              ),
            ),
          ],
        ],
      ),
    );

    // 下载 / 上传都能点开「文件列表」：整目录传输时最想知道哪个文件传了没。
    return InkWell(
      key: Key('transfer-tile-$taskId'),
      borderRadius: BorderRadius.circular(8),
      onTap: () => TransferDetailDialog.show(context, taskId: taskId),
      child: content,
    );
  }

  /// 明细行：跑着给文件数/大小/网速/剩余；跑完给文件数/大小/失败数。
  String _detail(
    AppLocalizations l10n,
    TransferTask task,
    RunProgress? progress,
  ) {
    final parts = <String>[];
    final total = progress?.totalFiles ?? task.totalFiles;
    final done = progress?.doneFiles ?? task.doneFiles;
    if (total > 0) {
      parts.add(l10n.progressFiles(done, total));
    } else if (task.active) {
      // 还没列出文件清单/还没 stat 完：给一句「正在列举」，别显示 0/0。
      parts.add(l10n.progressListing);
    }
    final bytes = progress?.totalBytes ?? task.totalBytes;
    final doneBytes = progress?.doneBytes ?? task.doneBytes;
    if (bytes > 0) {
      parts.add(
        l10n.progressTransferSize(formatBytes(doneBytes), formatBytes(bytes)),
      );
    }
    if (task.active) {
      // 网速与剩余时间是固定两段：取不到值就显示「-」「-:-」，只更新数值，
      // 不要让整段忽隐忽现（列表会跟着左右抖动）。
      final rate = progress?.displaySpeed ?? 0;
      parts.add(l10n.progressSpeedNow(rate > 0 ? formatSpeed(rate) : '-'));
      final eta = progress?.eta;
      parts.add(
        eta == null
            ? l10n.progressEtaUnknown
            : l10n.progressEta(formatDuration(eta)),
      );
    } else if (task.failedFiles > 0) {
      parts.add(l10n.progressFailedFiles(task.failedFiles));
    }
    return parts.join(' · ');
  }
}

Color _transferStatusColor(ThemeData theme, TransferTaskStatus status) =>
    switch (status) {
      TransferTaskStatus.queued => theme.colorScheme.onSurfaceVariant,
      TransferTaskStatus.running => theme.colorScheme.primary,
      TransferTaskStatus.success => Colors.green.shade700,
      TransferTaskStatus.partial => Colors.orange.shade700,
      TransferTaskStatus.failed => theme.colorScheme.error,
      TransferTaskStatus.cancelled => theme.colorScheme.outline,
      TransferTaskStatus.paused => Colors.orange.shade700,
      TransferTaskStatus.interrupted => Colors.orange.shade700,
    };

/// 活跃运行卡片：外壳只负责排版，每一块自己订阅需要的状态。
class _ActiveRun extends ConsumerWidget {
  const _ActiveRun();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 日志只给压缩看：一次要产好几个包、耗时也长，出问题得知道卡在哪一步。
    // 同步任务的信息（阶段、文件数、大小、失败数）全都已经在进度条和错误行
    // 里了，再挂个折叠日志只是噪音。
    final mode = ref.watch(runControllerProvider.select((s) => s.task?.mode));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _ActiveHeader(),
        const SizedBox(height: 12),
        const _ActiveProgress(),
        const _ActiveError(),
        const _ActiveQueue(),
        if (mode == TransferMode.compress) const _ActiveLog(),
      ],
    );
  }
}

/// 标题行：任务名 · 阶段 + 暂停/继续/取消/状态。
class _ActiveHeader extends ConsumerWidget {
  const _ActiveHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final info = ref.watch(
      runControllerProvider.select(
        (state) => (
          taskName: state.task?.name,
          recordTaskId: state.record?.taskId,
          phase: state.progress?.phase ?? state.record?.phase ?? RunPhase.idle,
          running: state.running,
          cancelling: state.cancelling,
          pausing: state.pausing,
          status: state.record?.status,
        ),
      ),
    );
    final name = info.taskName ?? info.recordTaskId ?? '';
    final status = info.status;

    return Row(
      children: [
        Expanded(
          child: Text(
            l10n.progressRunningTitle(name, phaseLabel(l10n, info.phase)),
            style: theme.textTheme.titleMedium,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        // 点了取消/暂停到真正停下之间还有一两秒（要等连接断掉），按钮换成这句
        // 提示，否则看起来像「点了没反应」。
        if (info.running && info.cancelling)
          Text(
            l10n.progressCancelling,
            key: const Key('progress-cancelling'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        else if (info.running && info.pausing)
          Text(
            l10n.progressPausing,
            key: const Key('progress-pausing'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        else if (info.running) ...[
          TextButton(
            key: const Key('progress-pause'),
            onPressed: () => ref.read(taskQueueProvider.notifier).pauseActive(),
            child: Text(l10n.progressPause),
          ),
          TextButton(
            key: const Key('progress-cancel'),
            onPressed: () =>
                unawaited(ref.read(taskQueueProvider.notifier).cancelActive()),
            child: Text(l10n.progressCancel),
          ),
        ] else if (status == RunStatus.paused) ...[
          TextButton(
            key: const Key('progress-resume'),
            onPressed: () =>
                unawaited(ref.read(taskQueueProvider.notifier).resumeActive()),
            child: Text(l10n.progressResume),
          ),
          // 暂停占住队列：不想继续就丢掉这一项，让后面的任务接着跑。
          TextButton(
            key: const Key('progress-discard'),
            onPressed: () =>
                unawaited(ref.read(taskQueueProvider.notifier).cancelActive()),
            child: Text(l10n.cancel),
          ),
        ] else if (status != null)
          _StatusBadge(status: status),
      ],
    );
  }
}

/// 进度条 + 传输指标。
///
/// 网络传输（上传/下载）额外给「已完成/总大小、百分比、5 秒平均网速、剩余
/// 时间」四项；压缩、校验这些阶段只报文件数，免得把压缩吞吐说成「网速」。
class _ActiveProgress extends ConsumerWidget {
  const _ActiveProgress();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final snapshot = ref.watch(
      runControllerProvider.select(
        (state) => (progress: state.progress, running: state.running),
      ),
    );
    final progress = snapshot.progress;
    if (progress == null) return const SizedBox.shrink();

    final percent = (progress.fraction * 100).round();
    final transfer = progress.phase == RunPhase.transfer;
    final eta = progress.eta;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: LinearProgressIndicator(value: progress.fraction)),
            const SizedBox(width: 10),
            Text(
              l10n.progressPercent(percent),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            if (transfer && progress.totalBytes > 0)
              Text(
                l10n.progressTransferSize(
                  formatBytes(progress.doneBytes),
                  formatBytes(progress.totalBytes),
                ),
                key: const Key('progress-transfer-size'),
                style: theme.textTheme.bodySmall,
              ),
            Text(
              l10n.progressFiles(progress.doneFiles, progress.totalFiles),
              style: theme.textTheme.bodySmall,
            ),
            if (transfer) ...[
              // 跑完就停手：结束后的「网速 0 B/s · 剩余 -:-」只会添乱。
              if (snapshot.running) ...[
                Text(
                  l10n.progressSpeedNow(
                    progress.displaySpeed > 0
                        ? formatSpeed(progress.displaySpeed)
                        : '-',
                  ),
                  key: const Key('progress-transfer-speed'),
                  style: theme.textTheme.bodySmall,
                ),
                Text(
                  eta == null
                      ? l10n.progressEtaUnknown
                      : l10n.progressEta(formatDuration(eta)),
                  key: const Key('progress-transfer-eta'),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ] else if (snapshot.running && progress.speed > 0) ...[
              Text(
                l10n.progressSpeedNow(formatSpeed(progress.speed)),
                style: theme.textTheme.bodySmall,
              ),
              if (eta != null)
                Text(
                  l10n.progressEta(formatDuration(eta)),
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ],
        ),
      ],
    );
  }
}

/// 错误提示与「补写清单」入口。
class _ActiveError extends ConsumerWidget {
  const _ActiveError();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final state = ref.watch(
      runControllerProvider.select(
        (state) => (
          errorCode: state.errorCode,
          // 部分完成（有文件失败）不走异常通道，错误码只在记录里。
          recordError: state.record?.error?.code,
          // 完整错误描述（HTTP 状态 / 响应体 / 套接字错误）。
          recordErrorMessage: state.record?.error?.message,
          running: state.running,
          // 压缩任务有独立的重跑入口（还要过口令门禁），这里不给通用重试。
          compress: state.task?.mode == TransferMode.compress,
        ),
      ),
    );
    final errorCode = state.errorCode ?? state.recordError;
    if (errorCode == null) return const SizedBox.shrink();

    // 取消是用户自己按的，不该用报错的红色——只在日志里留一条「已取消」。
    if (errorCode == 'run.cancelled') {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          l10n.runStatusCancelled,
          key: const Key('progress-cancelled'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Text(
          errorCode == 'remote.downloadFailed'
              ? l10n.progressDownloadFailed
              : l10n.progressError(errorCode),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.error,
          ),
        ),
        // 底层错误原样展示：网络问题必须看得到服务端返回了什么。页面本身就是
        // 列表，可纵向滚动；SelectableText 让用户能选中复制。
        if (state.recordErrorMessage?.trim().isNotEmpty ?? false) ...[
          const SizedBox(height: 4),
          SelectableText(
            state.recordErrorMessage!.trim(),
            key: const Key('progress-error-detail'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
        // 弹框里选了「稍后处理」也还有救：文件都在，补写清单就够，别逼用户
        // 重跑整个任务（无变更的运行根本不会走到写清单那一步）。
        if (!state.running && errorCode == manifestErrorCode) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('progress-retry-manifest'),
            onPressed: () async {
              final ok = await ref
                  .read(runControllerProvider.notifier)
                  .retryManifest();
              if (!context.mounted || ok) return;
              showAppAlert(context, l10n.manifestRetryFailed);
            },
            icon: const Icon(Icons.refresh, size: 16),
            label: Text(l10n.manifestRetryAction),
          ),
        ],
        // 网络等异常：重试复用原记录与检查点，已完成文件不重做。入队执行，
        // 仍受「同一时刻只跑一个」约束。
        if (!state.running &&
            !state.compress &&
            errorCode != manifestErrorCode &&
            errorCode != 'run.cancelled') ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('progress-retry-run'),
            onPressed: () {
              final view = ref.read(runControllerProvider);
              final task = view.task;
              final record = view.record;
              if (task == null || record == null) return;
              unawaited(
                ref
                    .read(taskQueueProvider.notifier)
                    .enqueueResume(task, record),
              );
            },
            icon: const Icon(Icons.refresh, size: 16),
            label: Text(l10n.retry),
          ),
        ],
      ],
    );
  }
}

/// 压缩模式的产物队列。
class _ActiveQueue extends ConsumerWidget {
  const _ActiveQueue();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final queue = ref.watch(
      runControllerProvider.select((state) => state.compressQueue),
    );
    if (queue.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text(l10n.progressCompressQueue, style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        for (final item in queue) _QueueRow(item: item),
      ],
    );
  }
}

/// 日志：只有展开时才占空间，且只在日志真的变化时重建。
class _ActiveLog extends ConsumerWidget {
  const _ActiveLog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final log = ref.watch(runControllerProvider.select((state) => state.log));

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 8),
          title: Text(l10n.progressLog, style: theme.textTheme.titleSmall),
          children: [
            SizedBox(
              height: 180,
              child: ListView.builder(
                itemCount: log.length,
                itemBuilder: (context, index) {
                  final event = log[log.length - 1 - index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      _logText(l10n, event),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: event.phase == null && !event.ok
                            ? theme.colorScheme.error
                            : null,
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _logText(AppLocalizations l10n, RunLogEvent event) {
    final phase = event.phase;
    if (phase != null) {
      return l10n.progressLogPhase(phaseLabel(l10n, phase));
    }
    final path = event.path ?? '';
    return event.ok
        ? l10n.progressLogFileDone(path)
        : l10n.progressLogFileFailed(path);
  }
}

/// 压缩队列行：产物名、百分比与文件数，一行一个 zip。
class _QueueRow extends StatelessWidget {
  const _QueueRow({required this.item});

  final CompressQueueItem item;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final (icon, color, label) = switch (item.status) {
      CompressQueueStatus.running => (
        Icons.archive_outlined,
        theme.colorScheme.primary,
        null,
      ),
      CompressQueueStatus.done => (
        Icons.check_circle_outline,
        Colors.green.shade700,
        l10n.progressQueueDone,
      ),
      CompressQueueStatus.failed => (
        Icons.error_outline,
        theme.colorScheme.error,
        l10n.progressQueueFailed,
      ),
      CompressQueueStatus.deleted => (
        Icons.delete_outline,
        theme.colorScheme.outline,
        l10n.progressQueueDeleted,
      ),
    };
    final percent = (item.fraction * 100).round();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ),
              Text(
                label ?? '$percent%',
                style: theme.textTheme.labelSmall?.copyWith(color: color),
              ),
            ],
          ),
          if (item.status == CompressQueueStatus.running) ...[
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: item.fraction,
                minHeight: 3,
              ),
            ),
          ],
          if (item.files > 0)
            Text(
              l10n.progressQueueFiles(item.files),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final RunStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final color = _statusColor(theme, status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withAlpha(31),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        statusLabel(l10n, status),
        style: theme.textTheme.labelMedium?.copyWith(color: color),
      ),
    );
  }
}

/// 历史行左侧的任务类型标签：压缩 / 同步 / 上传 / 下载。
///
/// 四种任务的文案直接借侧边栏与远端页已有的词，不另造一套。
class _TaskTypeTag extends StatelessWidget {
  const _TaskTypeTag({required this.type});

  final _TaskType? type;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final label = switch (type) {
      _TaskType.compress => l10n.navCompress,
      _TaskType.sync => l10n.navTasks,
      _TaskType.upload => l10n.remoteUpload,
      _TaskType.download => l10n.remoteDownload,
      null => '',
    };
    // 任务已经删掉时无从判断类型：留同宽占位，标题不会左右跳。
    if (label.isEmpty) return const SizedBox(width: 48);
    return SizedBox(
      width: 48,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            label,
            maxLines: 1,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _HistoryTile extends StatelessWidget {
  const _HistoryTile({required this.record, this.taskName, this.type});

  final RunRecord record;
  final String? taskName;

  /// 任务类型：左侧标签、计数单位与点开的详情都看它；任务已删除时为 null。
  final _TaskType? type;

  bool get isCompress => type == _TaskType.compress;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final parts = <String>[];
    if (record.plannedFiles > 0) {
      parts.add(
        isCompress
            ? l10n.progressArchives(record.doneFiles, record.plannedFiles)
            : l10n.progressFiles(record.doneFiles, record.plannedFiles),
      );
    }
    if (record.doneBytes > 0) parts.add(formatBytes(record.doneBytes));
    final finishedAt = record.finishedAt;
    if (finishedAt != null) {
      parts.add(formatDuration(finishedAt.difference(record.startedAt)));
    }
    final color = _statusColor(theme, record.status);
    return InkWell(
      onTap: () => RunDetailDialog.show(
        context,
        record: record,
        taskName: taskName,
        isCompress: isCompress,
      ),
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        // 左侧原来是「成功 = 绿色对勾」，现在改成任务类型标签：右侧本来就
        // 有执行结果，左侧再重复一次状态没意义。
        leading: _TaskTypeTag(type: type),
        title: Text(
          taskName ?? record.taskId,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(parts.join(' · ')),
        // 右侧两行：上面是执行结果（含「已取消」），下面是日期和时间。
        trailing: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              statusLabel(l10n, record.status),
              key: Key('run-status-${record.id}'),
              style: theme.textTheme.labelMedium?.copyWith(color: color),
            ),
            const SizedBox(height: 2),
            Text(
              DateFormat('yyyy-MM-dd HH:mm')
                  .format((finishedAt ?? record.startedAt).toLocal()),
              key: Key('run-time-${record.id}'),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Color _statusColor(ThemeData theme, RunStatus status) => switch (status) {
  RunStatus.success => Colors.green.shade700,
  RunStatus.partial => Colors.orange.shade700,
  RunStatus.failed => theme.colorScheme.error,
  RunStatus.cancelled => theme.colorScheme.outline,
  RunStatus.paused => Colors.orange.shade700,
  RunStatus.interrupted => Colors.orange.shade700,
  RunStatus.running => theme.colorScheme.primary,
  RunStatus.pending => theme.colorScheme.outline,
};
