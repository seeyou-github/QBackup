import '../../core/errors/app_error.dart';
import '../../domain/models/remote_entry.dart';
import '../../domain/retry/retry_policy.dart';
import '../../domain/rules/exclude_rule_engine.dart';
import 'webdav_path.dart';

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
    RetryPolicy? retry,
  }) : retry = retry ?? RetryPolicy(maxAttempts: 3);

  final RemoteList list;
  final ExcludeRuleEngine? excludes;
  final int concurrency;
  final RetryPolicy retry;

  Future<RemoteScanResult> scan(
    String root, {
    bool Function()? isCancelled,
  }) async {
    final entries = <String, RemoteEntry>{};
    var excludedFiles = 0;
    final prefix = WebDavPath.normalize(root);
    final queue = <String>[prefix];

    String relativeToRoot(String path) {
      if (prefix.isEmpty) return path;
      if (path == prefix) return '';
      if (path.startsWith('$prefix/')) return path.substring(prefix.length + 1);
      return path;
    }

    void collect(List<RemoteEntry> children, String parent) {
      for (final child in children) {
        final relPath = WebDavPath.normalize(
          relativeToRoot(WebDavPath.normalize(child.path)),
        );
        if (relPath.isEmpty || relPath == parent) continue;

        if (child.isDirectory) {
          final decision = excludes?.evaluate(relPath, isDir: true);
          if (decision != null && decision.excluded) {
            if (excludes!.canPruneDirectories) continue;
            queue.add(WebDavPath.normalize(child.path));
            continue;
          }
          entries[relPath] = child;
          queue.add(WebDavPath.normalize(child.path));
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
          retry
              .execute((_) => list(dir))
              .then((children) => collect(children, dir)),
      ]);
    }

    return RemoteScanResult(entries: entries, excludedFiles: excludedFiles);
  }
}
