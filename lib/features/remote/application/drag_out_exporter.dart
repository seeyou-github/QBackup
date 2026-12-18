import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logging/app_logger.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_entry.dart';
import '../../progress/application/transfer_tasks_controller.dart';

final dragOutExporterProvider = Provider<DragOutExporter>(DragOutExporter.new);

/// 桌面端拖出导出：把远端文件/文件夹拖到桌面 / 资源管理器 / 第三方文件管理器。
///
/// 松手位置已由 `WindowsDropTarget` 解析为目标文件夹，这里直接以该文件夹为
/// 目标在进度页建一条下载任务：进导出队列、同一时刻只跑一条、同一目标 + 同一
/// 批条目去重。下载任务把条目落到「目标文件夹/<条目名>」，完成即结束——没有
/// 临时目录，也不再模拟系统拖放。
class DragOutExporter {
  DragOutExporter(this._ref);

  final Ref _ref;

  /// 去重键：同设备、同目标文件夹、同一批条目（路径 / 类型 / 大小 / 修改时间）
  /// 视为同一条导出任务；目标文件夹不同则是两条任务。
  static String dedupeKey(
    RemoteConfig remote,
    List<RemoteEntry> entries, {
    required String targetDir,
  }) {
    final parts = <String>[remote.id, targetDir];
    for (final entry in entries) {
      final modified = entry.modified?.millisecondsSinceEpoch ?? 0;
      parts.add(
        '${entry.path}|${entry.isDirectory ? 'd' : 'f'}|'
        '${entry.size}|$modified',
      );
    }
    return parts.join(';');
  }

  /// 用户把 [entries] 松手到目标文件夹 [targetDir]：直接建下载任务，任务自己
  /// 落盘到该文件夹下。
  Future<void> export({
    required RemoteConfig remote,
    required List<RemoteEntry> entries,
    required String label,
    required String targetDir,
  }) async {
    final folder = targetDir.trim();
    if (!Platform.isWindows || entries.isEmpty || folder.isEmpty) return;
    final key = dedupeKey(remote, entries, targetDir: folder);
    final startedAt = DateTime.now();
    try {
      final taskId = await _ref
          .read(transferTasksProvider.notifier)
          .enqueueExportDownload(
            remote: remote,
            entries: entries,
            targetDir: folder,
            label: label,
            dedupeKey: key,
          );
      AppLogger.instance.info('ui', 'remote.dragOut.task', {
        'remoteId': remote.id,
        'path': entries.first.path,
        'count': entries.length,
        'label': label,
        'target': folder,
        'taskId': taskId,
        'ms': DateTime.now().difference(startedAt).inMilliseconds,
      });
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'ui',
        'remote.dragOut.taskFailed',
        error,
        stack,
        {'remoteId': remote.id, 'path': entries.first.path, 'target': folder},
      );
    }
  }
}
