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
typedef RemoteMove = Future<void> Function(
  RemoteConfig cfg,
  String from,
  String to,
);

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
    this.move,
    this.trashDir,
    this.concurrency = 4,
    RetryPolicy? retry,
    this.isCancelled,
    this.onFileDone,
    this.onFileFailed,
    this.onDeleteDone,
    this.onBytes,
    this.skipPaths = const {},
    this.uploadBatchId,
    this.uploadBatchLabel,
  }) : retry = retry ?? RetryPolicy();

  final RemoteService service;
  final RemoteConfig remote;
  final String localRoot;
  final String remoteRoot;
  final RemoteDelete? delete;
  final RemoteMove? move;

  /// 非空时删除操作改为「挪进目标端该目录」：目标端同步根下的子目录名
  /// （通常是 `.Delete`）。null = 真删。
  ///
  /// 只影响同步模式判定出来的删除项，与「目标端不支持删除」无关——挪动
  /// 走的是 MOVE，探测不到 [move] 会报 `run.moveUnsupported`。
  final String? trashDir;
  final int concurrency;
  final RetryPolicy retry;
  final bool Function()? isCancelled;
  final void Function(TransferOp op, String? digest)? onFileDone;
  final void Function(TransferOp op, AppError error)? onFileFailed;
  final void Function(TransferOp op)? onDeleteDone;

  /// 传输途中的累计字节（单个文件，从 0 起）。进度页靠它显示实时大小/网速。
  final void Function(TransferOp op, int doneBytes)? onBytes;
  final Set<String> skipPaths;

  /// 上传批次信息：局域网接收端在进度页显示同一条任务。
  final String? uploadBatchId;
  final String? uploadBatchLabel;
  RemoteUploadBatch? _uploadBatch;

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
    final batchId = uploadBatchId;
    _uploadBatch = batchId == null
        ? null
        : () {
            final batchOps = [
              for (final op in transfers)
                if (!skipPaths.contains(op.path)) op,
            ];
            return RemoteUploadBatch(
              id: batchId,
              label: uploadBatchLabel ?? '',
              totalFiles: batchOps.length,
              totalBytes: batchOps.fold<int>(
                0,
                (sum, op) => sum + (op.source?.size ?? 0),
              ),
              targetDir: PathUtils.normalize(remoteRoot),
            );
          }();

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
          // 带上本文件的摘要：调用方要「每传完一个就记账」，没有摘要的
          // 条目下次会被当成「没有内容基准」而重传。
          onFileDone?.call(op, digest);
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
        final handle = await uploadWithBatch(
          service,
          remote,
          localPath,
          _remotePath(op.path),
          _uploadBatch,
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
        final trash = trashDir;
        if (trash != null) {
          await _trashRemote(op);
          return null;
        }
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
        if (trashDir != null) {
          await _trashLocal(op);
          return null;
        }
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

  // ------------------------------------------------------------ 垃圾箱（不删）

  /// 把远端多余条目挪进垃圾箱：`<远端根>/.Delete/<原相对路径>`。
  ///
  /// 目录也是一条 MOVE：WebDAV 的 MOVE 打在 collection 上就是整棵子树，
  /// 正好对应「删了整个文件夹就把文件夹挪过去」。
  ///
  /// 目标父级必须自己补齐：MOVE 不会替我们建父目录，缺了直接 409。
  ///
  /// **目录撞名会加序号**（`.Delete/Txt (2)`）：先删了 `Txt/a.txt`（进
  /// `.Delete/Txt/a.txt`），后来又删了整个 `Txt`，如果直接覆盖，之前那份
  /// 垃圾就没了——「不删除」的功能不能反过来丢数据。文件撞名则按后一次
  /// 覆盖（同一个路径的最新版本），这也是文件系统的常规预期。
  Future<void> _trashRemote(TransferOp op) async {
    final mover = move;
    if (mover == null) {
      throw const AppError(
        AppErrorCategory.config,
        code: 'run.moveUnsupported',
        message: '目标端不支持移动，无法把删除项挪进 .Delete',
      );
    }
    final trashRoot = _joinRemote(remoteRoot, trashDir!);
    final from = _remotePath(op.path);
    final base = _joinRemote(trashRoot, op.path);
    final to = op.isDir ? await _freeRemoteTrashPath(base) : base;
    final parent = _parentOf(to);
    if (parent.isNotEmpty) await service.mkdir(remote, parent);
    try {
      await mover(remote, from, to);
    } on AppError catch (error) {
      // 源已经不在（上一轮挪过、或被外部删了）：没有东西要挪，不算失败。
      if (error.code == 'webdav.notFound' || error.code == 'local.notFound') {
        return;
      }
      rethrow;
    }
  }

  /// 本地删除同样进垃圾箱：`<本地根>/.Delete/<原相对路径>`。
  Future<void> _trashLocal(TransferOp op) async {
    final trashRoot = _localPath(trashDir!);
    final base = '$trashRoot/${op.path}';
    try {
      if (op.isDir) {
        final dir = Directory(_localPath(op.path));
        if (!await dir.exists()) return;
        final target = await _freeLocalTrashPath(base);
        await File(target).parent.create(recursive: true);
        await dir.rename(target);
        return;
      }
      final file = File(_localPath(op.path));
      if (!await file.exists()) return;
      await _prepareLocalTrashTarget(base);
      await file.rename(base);
    } on FileSystemException catch (error) {
      throw AppError(
        AppErrorCategory.disk,
        code: 'io.local',
        message: error.toString(),
      );
    }
  }

  /// 文件撞名：清掉旧的那份再改名（Windows 上 rename 到已存在目标会直接失败）。
  Future<void> _prepareLocalTrashTarget(String target) async {
    final parent = File(target).parent;
    await parent.create(recursive: true);
    final dir = Directory(target);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
      return;
    }
    final file = File(target);
    if (await file.exists()) await file.delete();
  }

  /// 目录撞名：`X` 已存在就依次试 `X (2)`、`X (3)`…，绝不覆盖已有的垃圾。
  Future<String> _freeLocalTrashPath(String base) async {
    for (var index = 1; index < 100; index++) {
      final candidate = index == 1 ? base : '$base ($index)';
      if (!await Directory(candidate).exists() &&
          !await File(candidate).exists()) {
        return candidate;
      }
    }
    return '$base (${DateTime.now().millisecondsSinceEpoch})';
  }

  /// 远端目录撞名判定：列一次目标父目录看名字在不在。
  ///
  /// 只在「整个目录被删」时问一次（目录级删除本来就少），文件挪动不会走到这里。
  Future<String> _freeRemoteTrashPath(String base) async {
    for (var index = 1; index < 100; index++) {
      final candidate = index == 1 ? base : '$base ($index)';
      if (!await _remoteTrashOccupied(candidate)) return candidate;
    }
    return '$base (${DateTime.now().millisecondsSinceEpoch})';
  }

  Future<bool> _remoteTrashOccupied(String path) async {
    final parent = _parentOf(path);
    final name = _baseName(path);
    try {
      final entries = await service.list(remote, parent);
      return entries.any((entry) => _baseName(entry.path) == name);
    } on AppError catch (error) {
      if (error.code == 'webdav.notFound' || error.code == 'local.notFound') {
        return false;
      }
      rethrow;
    }
  }

  static String _baseName(String path) {
    final normalized = path.replaceAll(RegExp(r'[\\/]+$'), '');
    final index = normalized.lastIndexOf(RegExp(r'[\\/]'));
    if (index < 0) return normalized;
    return normalized.substring(index + 1);
  }

  static String _parentOf(String path) {
    final normalized = path.replaceAll(RegExp(r'[\\/]+$'), '');
    final index = normalized.lastIndexOf(RegExp(r'[\\/]'));
    if (index <= 0) return '';
    return normalized.substring(0, index);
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
