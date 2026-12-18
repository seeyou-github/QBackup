import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/app_paths.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/logging/app_logger.dart';
import '../../../data/services/remote_download_service.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_entry.dart';
import '../../../domain/services/remote_service.dart';

/// 把远端条目先落到 `AppData/temp/drag-out/`，再交给系统 OLE 拖拽。
///
/// Windows 的 `CF_HDROP` 只能携带本机真实存在的路径，而「拖到资源管理器」
/// 是系统在拖放开始时按真实路径去复制/移动的；远端文件没有本地路径，所以
/// 只能先按拖拽意图下载一份临时副本。副本在拖拽后保留一段时间，避免
/// 资源管理器异步复制还没结束就被删掉。
///
/// 文件按「远端 id + 路径 + 大小 + 修改时间」缓存：一次拖出被松手打断、
/// 或者同一个文件再拖一次时，直接用已落盘的副本，不必重新下载。
class DragOutStager {
  DragOutStager();

  static const _dirName = 'drag-out';
  static const _staleAfter = Duration(hours: 2);

  final Map<String, String> _stagedFiles = {};

  Future<String> stageRemoteEntry({
    required RemoteService service,
    required RemoteConfig remote,
    required RemoteEntry entry,
  }) async {
    final cacheKey = entry.isDirectory ? null : _cacheKey(remote, entry);
    if (cacheKey != null) {
      final cached = _stagedFiles[cacheKey];
      if (cached != null && File(cached).existsSync()) return cached;
      _stagedFiles.remove(cacheKey);
    }
    final temp = await AppPaths.temp();
    final root = Directory(p.join(temp.path, _dirName));
    await root.create(recursive: true);
    await _cleanupStale(root);
    final stage = await root.createTemp('stage_');
    final name = entry.name.trim();
    final target = name.isEmpty ? p.basename(entry.path) : name;
    final targetPath = p.join(stage.path, target);
    final download = RemoteDownloadService(
      service: service,
      remote: remote,
      targetDir: stage.path,
    );
    try {
      final items = await download.plan([entry]);
      final outcome = await download.run(items);
      if (outcome.failed > 0 || outcome.errorCode != null) {
        throw AppError(
          AppErrorCategory.network,
          code: outcome.errorCode ?? 'remote.downloadFailed',
          message: outcome.errorMessage,
        );
      }
      if (entry.isDirectory) {
        await Directory(targetPath).create(recursive: true);
      }
      if (cacheKey != null) _stagedFiles[cacheKey] = targetPath;
      // 资源管理器拖放后的复制可能异步进行：不立即删临时副本，交给下一次
      // 导出/重启时的过期清理，避免复制还没结束文件就没了。
      return targetPath;
    } on Object {
      try {
        await stage.delete(recursive: true);
      } on Object {
        // 删不掉留给过期清理。
      }
      rethrow;
    }
  }

  String _cacheKey(RemoteConfig remote, RemoteEntry entry) {
    final modified = entry.modified?.millisecondsSinceEpoch ?? 0;
    return '${remote.id}|${entry.path}|${entry.size}|$modified';
  }

  Future<void> _cleanupStale(Directory root) async {
    final cutoff = DateTime.now().subtract(_staleAfter);
    try {
      await for (final entity in root.list(followLinks: false)) {
        if (entity is! Directory) continue;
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
