import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/app_paths.dart';
import '../../../core/logging/app_logger.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_entry.dart';

/// 一次拖出导出在本地临时目录里的落点。
class DragOutExportPlan {
  const DragOutExportPlan({
    required this.directory,
    required this.paths,
    required this.cached,
  });

  /// 下载任务的目标目录（`AppData/temp/drag-out/cache_<hash>`）。
  final String directory;

  /// 交给系统 OLE 拖放的本地路径（每个拖出的条目一个，位于 [directory] 下）。
  final List<String> paths;

  /// 目录里已经有完整副本（文件且大小/修改时间未变），不需要重新下载。
  final bool cached;
}

/// 拖出导出用的本地临时副本管理。
///
/// Windows 的 `CF_HDROP` 只能携带本机真实存在的路径；远端文件/文件夹没有
/// 本地路径，所以拖出时先由进度页的下载任务落到 `AppData/temp/drag-out/`
/// 下的一个缓存目录，再由系统 OLE 投放到桌面 / 资源管理器 / 第三方文件管理器。
///
/// 目录按「远端 id + 每个条目的路径/大小/修改时间」哈希命名：
/// - 同一批文件重复拖出直接复用已落盘的副本，不再下载、也不再建重复任务；
/// - 文件夹不缓存（远端目录内容可能在服务端未更新目录修改时间的情况下变化），
///   每次拖出重新下载，但并发拖出同一文件夹仍由调用方按 [dedupeKey] 去重；
/// - 过期目录（默认 2 小时）在下次导出时清理。
class DragOutStager {
  DragOutStager();

  static const _dirName = 'drag-out';
  static const _staleAfter = Duration(hours: 2);
  static const _readyMarker = '.qbackup-ready';

  /// 去重键：同一批远端条目（同设备、同路径、同大小/修改时间）视为同一导出。
  static String dedupeKey(RemoteConfig remote, List<RemoteEntry> entries) {
    final parts = <String>[remote.id];
    for (final entry in entries) {
      final modified = entry.modified?.millisecondsSinceEpoch ?? 0;
      parts.add(
        '${entry.path}|${entry.isDirectory ? 'd' : 'f'}|'
        '${entry.size}|$modified',
      );
    }
    return parts.join(';');
  }

  /// 计算本次导出的缓存目录与最终路径；文件缓存命中时 [DragOutExportPlan.cached]
  /// 为 true，调用方可以直接投放。
  Future<DragOutExportPlan> prepare({
    required RemoteConfig remote,
    required List<RemoteEntry> entries,
  }) async {
    final temp = await AppPaths.temp();
    final root = Directory(p.join(temp.path, _dirName));
    await root.create(recursive: true);
    await _cleanupStale(root);
    // 文件夹不缓存：每次重新下载，避免远端目录内容变了还拿旧副本；同时用
    // 时间戳区分目录，避免上一次导出（资源管理器可能还在异步复制）被覆盖。
    final cacheable = entries.every((entry) => !entry.isDirectory);
    final keyText = cacheable
        ? dedupeKey(remote, entries)
        : '${dedupeKey(remote, entries)}|${DateTime.now().microsecondsSinceEpoch}';
    final key = _hash(keyText);
    final dir = Directory(p.join(root.path, 'cache_$key'));
    final paths = [
      for (final entry in entries) p.join(dir.path, _entryName(entry)),
    ];
    final marker = File(p.join(dir.path, _readyMarker));
    final cached =
        cacheable &&
        marker.existsSync() &&
        paths.every((path) => FileSystemEntity.typeSync(path) != _notFound);
    if (!cached && dir.existsSync()) {
      try {
        await dir.delete(recursive: true);
      } on Object catch (error, stack) {
        AppLogger.instance.exception(
          'remote',
          'dragOut.resetFailed',
          error,
          stack,
          {'path': dir.path},
        );
      }
    }
    if (!cached) {
      await dir.create(recursive: true);
    }
    return DragOutExportPlan(directory: dir.path, paths: paths, cached: cached);
  }

  /// 下载任务成功后写入就绪标记：下次拖出同一批文件可直接复用。
  Future<void> markReady(DragOutExportPlan plan) async {
    await File(p.join(plan.directory, _readyMarker))
        .writeAsString('ok', flush: true);
  }

  static const _notFound = FileSystemEntityType.notFound;

  static String _entryName(RemoteEntry entry) {
    final name = entry.name;
    return name.isEmpty ? p.basename(entry.path) : name;
  }

  /// FNV-1a 哈希：稳定、跨进程一致，用来做目录名（保持非负，便于转十六进制）。
  static String _hash(String value) {
    var hash = 0xcbf29ce484222325 & 0x7FFFFFFFFFFFFFFF;
    for (final unit in value.codeUnits) {
      hash = (hash ^ unit) * 0x100000001b3 & 0x7FFFFFFFFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  Future<void> _cleanupStale(Directory root) async {
    final cutoff = DateTime.now().subtract(_staleAfter);
    try {
      await for (final entity in root.list(followLinks: false)) {
        try {
          final stat = await entity.stat();
          if (stat.modified.isBefore(cutoff)) {
            await entity.delete(recursive: true);
          }
        } on Object catch (error, stack) {
          AppLogger.instance.exception(
            'remote',
            'dragOut.cleanupFailed',
            error,
            stack,
            {'path': entity.path},
          );
        }
      }
    } on Object {
      // 清理失败不影响当前拖拽。
    }
  }
}
