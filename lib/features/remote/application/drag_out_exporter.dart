import 'dart:async';
import 'dart:io';
import 'dart:ui' show Offset;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logging/app_logger.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_entry.dart';
import '../../../domain/models/transfer_task.dart';
import '../../../platform/windows_file_drag.dart';
import '../../../platform/windows_pointer_probe.dart';
import '../../progress/application/transfer_tasks_controller.dart';
import 'drag_out_stager.dart';

final dragOutExporterProvider = Provider<DragOutExporter>(DragOutExporter.new);

/// 桌面端拖出导出：把远端文件/文件夹拖到桌面 / 资源管理器 / 第三方文件管理器。
///
/// 松手后不再要求用户「再拖一次」：先在进度页建一条下载任务（进导出队列、
/// 同一时刻只跑一条、同一条目去重），下载完成后自动把临时副本投放到松手位置。
/// 投放前会确认松手位置下的顶层窗口仍是原来的那个窗口，避免文件落到别处。
class DragOutExporter {
  DragOutExporter(this._ref);

  final Ref _ref;

  final DragOutStager _stager = DragOutStager();

  /// 正在下载 / 排队的导出：去重键 → 投放请求。
  final Map<String, _PendingDrop> _pending = {};

  /// 用户把 [entries] 松手到窗口外的 [dropPoint]（屏幕物理像素）。
  Future<void> export({
    required RemoteConfig remote,
    required List<RemoteEntry> entries,
    required String label,
    required Offset dropPoint,
    required int targetHwnd,
  }) async {
    if (!Platform.isWindows || entries.isEmpty) return;
    final key = DragOutStager.dedupeKey(remote, entries);
    final existing = _pending[key];
    if (existing != null) {
      // 同一条目正在下载/排队：只更新投放点，不建重复任务。
      existing.dropPoint = dropPoint;
      existing.targetHwnd = targetHwnd;
      AppLogger.instance.info('ui', 'remote.dragOut.merge', {
        'remoteId': remote.id,
        'path': entries.first.path,
        'count': entries.length,
      });
      return;
    }
    final pending = _PendingDrop(
      key: key,
      dropPoint: dropPoint,
      targetHwnd: targetHwnd,
    );
    _pending[key] = pending;
    final startedAt = DateTime.now();
    try {
      final plan = await _stager.prepare(remote: remote, entries: entries);
      pending.plan = plan;
      if (plan.cached) {
        _pending.remove(key);
        AppLogger.instance.info('ui', 'remote.dragOut.cacheHit', {
          'remoteId': remote.id,
          'path': entries.first.path,
          'count': entries.length,
        });
        await _deliver(plan.paths, pending.dropPoint, pending.targetHwnd, key);
        return;
      }
      final taskId = await _ref
          .read(transferTasksProvider.notifier)
          .enqueueExportDownload(
            remote: remote,
            entries: entries,
            targetDir: plan.directory,
            label: label,
            dedupeKey: key,
            onSettled: (task, ok) => _onSettled(key, task, ok),
          );
      AppLogger.instance.info('ui', 'remote.dragOut.task', {
        'remoteId': remote.id,
        'path': entries.first.path,
        'count': entries.length,
        'label': label,
        'taskId': taskId,
        'ms': DateTime.now().difference(startedAt).inMilliseconds,
      });
    } on Object catch (error, stack) {
      _pending.remove(key);
      AppLogger.instance.exception(
        'ui',
        'remote.dragOut.prepareFailed',
        error,
        stack,
        {'remoteId': remote.id, 'path': entries.first.path},
      );
    }
  }

  void _onSettled(String key, TransferTask task, bool ok) {
    final pending = _pending.remove(key);
    if (pending == null) return;
    if (!ok) {
      AppLogger.instance.info('ui', 'remote.dragOut.taskFailed', {
        'taskId': task.id,
        'status': task.status.name,
        'error': task.errorCode ?? '',
      });
      return;
    }
    unawaited(_completeAndDrop(pending, task));
  }

  Future<void> _completeAndDrop(_PendingDrop pending, TransferTask task) async {
    final plan = pending.plan;
    if (plan == null) return;
    try {
      await _stager.markReady(plan);
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'remote.dragOut.markReadyFailed',
        error,
        stack,
        {'dir': plan.directory},
      );
    }
    await _deliver(
      plan.paths,
      pending.dropPoint,
      pending.targetHwnd,
      pending.key,
      taskId: task.id,
    );
  }

  /// 在松手位置自动完成一次 OLE 投放。
  Future<void> _deliver(
    List<String> paths,
    Offset dropPoint,
    int targetHwnd,
    String key, {
    String? taskId,
  }) async {
    if (paths.isEmpty) return;
    if (WindowsPointerProbe.isPrimaryButtonDown()) {
      AppLogger.instance.info('ui', 'remote.dragOut.dropSkipped', {
        'reason': 'buttonDown',
        'key': key,
      });
      return;
    }
    final currentHwnd = WindowsPointerProbe.rootWindowAt(dropPoint);
    if (targetHwnd != 0 && currentHwnd != targetHwnd) {
      AppLogger.instance.info('ui', 'remote.dragOut.dropSkipped', {
        'reason': 'targetChanged',
        'key': key,
        'expected': targetHwnd,
        'actual': currentHwnd,
        'className': WindowsPointerProbe.classNameOf(currentHwnd),
      });
      return;
    }
    final result = WindowsFileDrag.startFiles(paths, dropPoint: dropPoint);
    AppLogger.instance.info('ui', 'remote.dragOut.ole', {
      'key': key,
      'taskId': taskId ?? '',
      'count': paths.length,
      'target': WindowsPointerProbe.classNameOf(targetHwnd),
      'started': result.started,
      'accepted': result.accepted,
      'hr': '0x${(result.hr & 0xFFFFFFFF).toRadixString(16)}',
      'effect': result.effect,
      'error': result.error ?? '',
    });
  }
}

class _PendingDrop {
  _PendingDrop({
    required this.key,
    required this.dropPoint,
    required this.targetHwnd,
  });

  final String key;
  Offset dropPoint;
  int targetHwnd;
  DragOutExportPlan? plan;
}
