import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/models/remote_entry.dart';
import '../../domain/retry/retry_policy.dart';
import '../../domain/rules/exclude_rule_engine.dart';
import '../../domain/rules/path_utils.dart';

class RemoteScanResult {
  const RemoteScanResult({required this.entries, this.excludedFiles = 0});

  /// 相对路径（`/` 分隔）→ 条目；包含目录。
  final Map<String, RemoteEntry> entries;

  final int excludedFiles;
}

typedef RemoteList = Future<List<RemoteEntry>> Function(String path);

/// 远端目录扫描（设计文档 §6.2）：逐目录 PROPFIND Depth:1 的 BFS，
/// 并发受限；单目录失败按重试策略独立重试，auth/tls 等分类不重试。
class RemoteScanner {
  RemoteScanner({
    required this.list,
    this.excludes,
    this.concurrency = 2,
    this.reservedDirs = defaultReservedDirs,
    RetryPolicy? retry,
  }) : retry = retry ?? RetryPolicy(maxAttempts: 3);

  /// 应用自己占用的顶层目录名，扫描时整体跳过（不递归、不计数）。
  /// 与 `VerifyManifest.directory` 的顶层目录一致。
  static const defaultReservedDirs = {'.qbackup'};

  final RemoteList list;
  final ExcludeRuleEngine? excludes;
  final int concurrency;
  final Set<String> reservedDirs;
  final RetryPolicy retry;

  bool isReserved(String relPath) {
    final segments = PathUtils.segments(relPath);
    return segments.isNotEmpty && reservedDirs.contains(segments.first);
  }

  Future<RemoteScanResult> scan(
    String root, {
    bool Function()? isCancelled,
  }) async {
    final entries = <String, RemoteEntry>{};
    var excludedFiles = 0;
    final prefix = PathUtils.normalize(root);
    final queue = <String>[prefix];

    String relativeToRoot(String path) {
      if (prefix.isEmpty) return path;
      if (path == prefix) return '';
      if (path.startsWith('$prefix/')) return path.substring(prefix.length + 1);
      return path;
    }

    void collect(List<RemoteEntry> children, String parent) {
      for (final child in children) {
        final relPath = PathUtils.normalize(
          relativeToRoot(PathUtils.normalize(child.path)),
        );
        if (relPath.isEmpty || relPath == parent) continue;
        // `.qbackup/` 是应用自己写的元数据目录（清单、运行状态）。
        // 它绝不能进入条目表：否则同步模式会把它当成「远端多余文件」删掉，
        // 增量基准随之丢失，下次运行又退化成全量重传。
        if (isReserved(relPath)) continue;

        if (child.isDirectory) {
          final decision = excludes?.evaluate(relPath, isDir: true);
          if (decision != null && decision.excluded) {
            if (excludes!.canPruneDirectories) continue;
            queue.add(PathUtils.normalize(child.path));
            continue;
          }
          entries[relPath] = child;
          queue.add(PathUtils.normalize(child.path));
          continue;
        }
        if (excludes?.evaluate(relPath, isDir: false).excluded ?? false) {
          excludedFiles++;
          continue;
        }
        entries[relPath] = child;
      }
    }

    while (queue.isNotEmpty) {
      if (isCancelled?.call() ?? false) {
        throw const AppError(AppErrorCategory.cancelled, code: 'run.cancelled');
      }
      final batch = <String>[];
      while (queue.isNotEmpty && batch.length < concurrency) {
        batch.add(queue.removeAt(0));
      }
      await Future.wait([
        for (final dir in batch)
          _listOrEmpty(dir).then((children) => collect(children, dir)),
      ]);
    }

    return RemoteScanResult(entries: entries, excludedFiles: excludedFiles);
  }

  /// 目录不存在按「空目录」处理。
  ///
  /// 首次同步时远端根目录往往还不存在（用户刚建任务、还没上传过任何东西），
  /// 这时把 404 当成失败会让「第一次运行」直接报错——而它恰恰是最常见的场景。
  Future<List<RemoteEntry>> _listOrEmpty(String dir) async {
    try {
      return await retry.execute((_) => list(dir));
    } on AppError catch (error) {
      if (error.code == 'webdav.notFound' || error.code == 'local.notFound') {
        AppLogger.instance.debug('remote', 'list.missing', {'path': dir});
        return const [];
      }
      rethrow;
    }
  }
}
