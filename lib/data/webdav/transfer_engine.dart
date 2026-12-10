import 'dart:io';

import '../../core/errors/app_error.dart';
import '../../domain/models/remote.dart';
import '../../domain/models/task.dart';
import '../../domain/planning/diff_planner.dart';
import '../../domain/retry/retry_policy.dart';
import '../../domain/rules/path_utils.dart';
import '../../domain/services/remote_service.dart';
import '../verify/hash.dart';

typedef RemoteDelete = Future<void> Function(RemoteConfig cfg, String path);

class TransferFailure {
  const TransferFailure({
    required this.path,
    required this.error,
    required this.attempts,
  });

  final String path;
  final AppError error;
  final int attempts;
}

class TransferResult {
  const TransferResult({
    this.succeeded = 0,
    this.skipped = 0,
    this.deleted = 0,
    this.failures = const [],
    this.digests = const {},
  });

  final int succeeded;
  final int skipped;
  final int deleted;
  final List<TransferFailure> failures;

  /// 本次真正上传成功的文件 → md5。收尾写快照时用，省掉再读一遍文件。
  ///
  /// 只有在传输管道里拿到**完整**字节摘要时才有值；本地 copy 这类拦不到
  /// 顺序读流的实现会走整文件回退，同样有值。
  final Map<String, String> digests;

  bool get hasFailures => failures.isNotEmpty;
}

/// 直连模式传输执行（设计文档 §6.5/§8.2）：先传输后删除；父目录由
/// RemoteService 上传/下载时确保；失败按 [RetryPolicy] 逐文件重试，
/// 致命分类（auth/tls/disk/permission/guard/config/cancelled）中止整个队列。
class TransferEngine {
  TransferEngine({
    required this.service,
    required this.remote,
    required this.localRoot,
    required this.remoteRoot,
    this.delete,
    this.concurrency = 4,
    RetryPolicy? retry,
    this.isCancelled,
    this.onFileDone,
    this.onFileFailed,
    this.onDeleteDone,
    this.onBytes,
    this.skipPaths = const {},
  }) : retry = retry ?? RetryPolicy();

  final RemoteService service;
  final RemoteConfig remote;
  final String localRoot;
  final String remoteRoot;
  final RemoteDelete? delete;
  final int concurrency;
  final RetryPolicy retry;
  final bool Function()? isCancelled;
  final void Function(TransferOp op)? onFileDone;
  final void Function(TransferOp op, AppError error)? onFileFailed;
  final void Function(TransferOp op)? onDeleteDone;

  /// 传输途中的累计字节（单个文件，从 0 起）。进度页靠它显示实时大小/网速。
  final void Function(TransferOp op, int doneBytes)? onBytes;
  final Set<String> skipPaths;

  Future<TransferResult> run(DiffPlan plan) async {
    final transfers = [
      for (final op in plan.operations)
        if (!op.isDelete) op,
    ];
    final deletes = [
      for (final op in plan.operations)
        if (op.isDelete) op,
    ];

    var succeeded = 0;
    var skipped = 0;
    var deleted = 0;
    final failures = <TransferFailure>[];
    final digests = <String, String>{};
    AppError? fatal;

    var next = 0;
    Future<void> worker() async {
      while (true) {
        if (fatal != null) return;
        if (isCancelled?.call() ?? false) {
          fatal = const AppError(
            AppErrorCategory.cancelled,
            code: 'run.cancelled',
          );
          return;
        }
        if (next >= transfers.length) return;
        final op = transfers[next++];
        if (skipPaths.contains(op.path)) {
          skipped++;
          continue;
        }

        var attempts = 0;
        String? digest;
        try {
          await retry.execute((attempt) async {
            attempts = attempt;
            // 取消后会主动断开连接，在途传输以「网络错误」结束。这里必须
            // 先看令牌，否则会被当成可重试的抖动，白等一轮重试还接着传。
            if (isCancelled?.call() ?? false) {
              throw const AppError(
                AppErrorCategory.cancelled,
                code: 'run.cancelled',
              );
            }
            digest = await _transfer(op);
            return true;
          });
          succeeded++;
          if (digest != null) digests[op.path] = digest!;
          onFileDone?.call(op);
        } on Object catch (error) {
          // 暂停/取消会主动断连，在途文件无论抛网络错误还是「客户端已关闭」
          // 的 StateError，都按令牌收尾，不能给这次运行记一个失败文件。
          if (isCancelled?.call() ?? false) {
            fatal = const AppError(
              AppErrorCategory.cancelled,
              code: 'run.cancelled',
            );
            return;
          }
          if (error is! AppError) rethrow;
          if (error.category == AppErrorCategory.cancelled) {
            fatal = error;
            return;
          }
          failures.add(
            TransferFailure(path: op.path, error: error, attempts: attempts),
          );
          onFileFailed?.call(op, error);
          if (_isFatal(error)) {
            fatal = error;
            return;
          }
        }
      }
    }

    final workers = concurrency < 1 ? 1 : concurrency;
    await Future.wait([for (var index = 0; index < workers; index++) worker()]);
    if (fatal != null) throw fatal!;

    for (final op in deletes) {
      if (isCancelled?.call() ?? false) {
        throw const AppError(AppErrorCategory.cancelled, code: 'run.cancelled');
      }
      if (skipPaths.contains(op.path)) {
        skipped++;
        continue;
      }
      try {
        await retry.execute((_) {
          // 断连后的退避重试不能再发出 DELETE：暂停了就不该继续删文件。
          if (isCancelled?.call() ?? false) {
            throw const AppError(
              AppErrorCategory.cancelled,
              code: 'run.cancelled',
            );
          }
          return _transfer(op);
        });
        deleted++;
        onDeleteDone?.call(op);
      } on Object catch (error) {
        if (isCancelled?.call() ?? false) {
          throw const AppError(
            AppErrorCategory.cancelled,
            code: 'run.cancelled',
          );
        }
        if (error is! AppError) rethrow;
        if (error.category == AppErrorCategory.cancelled || _isFatal(error)) {
          rethrow;
        }
        failures.add(TransferFailure(path: op.path, error: error, attempts: 0));
        onFileFailed?.call(op, error);
      }
    }

    return TransferResult(
      succeeded: succeeded,
      skipped: skipped,
      deleted: deleted,
      failures: failures,
      digests: digests,
    );
  }

  /// 执行单个操作。上传分支返回该文件的 md5（供写快照），其余返回 null。
  Future<String?> _transfer(TransferOp op) async {
    void report(int done) => onBytes?.call(op, done);
    switch (op.type) {
      case TransferOpType.upload:
        final localPath = _localPath(op.path);
        final hasher = IncrementalHasher(ChecksumPolicy.md5);
        final handle = await service.upload(
          remote,
          localPath,
          _remotePath(op.path),
          onProgress: report,
          onSourceChunk: hasher.add,
          onSourceRestart: hasher.reset,
        );
        await handle.done;
        // 管道里没拿到完整字节（本地 copy、源文件途中被改）时
        // 回退整文件哈希。快照是后续所有增量的基准，宁可贵一点也不能写错。
        final expected = op.source?.size ?? -1;
        // 空文件同样走管道摘要：`expected > 0` 会把它推去整文件回退，而整文件
        // 哈希读空流拿不到任何摘要，会直接抛 StateError。
        if (expected >= 0 && hasher.bytes == expected) {
          return hasher.finish();
        }
        // 传输**已经成功**，这里读不出来绝不能反过来把文件判失败——那会让整次
        // 运行报错、快照也不写，下次全量重传。按「摘要未知」返回 null，收尾写
        // 快照时会跳过该条目并记一条 warn。
        try {
          return await hashFile(localPath, ChecksumPolicy.md5);
        } on Object {
          return null;
        }
      case TransferOpType.download:
        final handle = await service.download(
          remote,
          _remotePath(op.path),
          _localPath(op.path),
          onProgress: report,
        );
        await handle.done;
        // 下载后把本地 mtime 对齐到远端条目。否则本地文件的 mtime 永远是
        // 「刚写完的时间」，反向增量判定会认为源（远端）比本地旧/新不一致，
        // 每轮都重新下载一遍。
        await _restoreModified(op);
      case TransferOpType.deleteRemote:
        final deleteFn = delete;
        if (deleteFn == null) {
          throw const AppError(
            AppErrorCategory.config,
            code: 'run.deleteUnsupported',
          );
        }
        // WebDAV 的 DELETE 打在 collection 上就是递归删除，目录同样走这条。
        await deleteFn(remote, _remotePath(op.path));
      case TransferOpType.deleteLocal:
        if (op.isDir) {
          final dir = Directory(_localPath(op.path));
          if (!await dir.exists()) return null;
          try {
            await dir.delete(recursive: true);
          } on FileSystemException catch (error) {
            throw AppError(
              AppErrorCategory.disk,
              code: 'io.local',
              message: error.toString(),
            );
          }
          return null;
        }
        final file = File(_localPath(op.path));
        if (!await file.exists()) return null;
        try {
          await file.delete();
        } on FileSystemException catch (error) {
          throw AppError(
            AppErrorCategory.disk,
            code: 'io.local',
            message: error.toString(),
          );
        }
        return null;
    }
    return null;
  }

  /// 把本地文件的 mtime 对齐到远端条目（反向同步的增量基准）。
  /// 设置失败不阻断传输：最坏结果是下一轮多下载一次。
  Future<void> _restoreModified(TransferOp op) async {
    final modified = op.source?.modified;
    if (modified == null) return;
    try {
      await File(_localPath(op.path)).setLastModified(modified);
    } on FileSystemException {
      // 只读盘、权限不足等场景忽略。
    }
  }

  bool _isFatal(AppError error) => switch (error.category) {
    AppErrorCategory.auth ||
    AppErrorCategory.tls ||
    AppErrorCategory.disk ||
    AppErrorCategory.permission ||
    AppErrorCategory.guard ||
    AppErrorCategory.config ||
    AppErrorCategory.cancelled => true,
    _ => false,
  };

  String _localPath(String relPath) {
    if (localRoot.trim().isEmpty) return relPath;
    return '${localRoot.replaceAll(RegExp(r'[\\/]+$'), '')}/$relPath';
  }

  String _remotePath(String relPath) => _joinRemote(remoteRoot, relPath);

  static String _joinRemote(String root, String relPath) {
    if (root.trim().isEmpty) return relPath;
    return PathUtils.join(root, relPath);
  }
}
