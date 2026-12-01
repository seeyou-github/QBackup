import 'dart:io';

import '../../core/errors/app_error.dart';
import '../models/fs_entry.dart';
import '../rules/exclude_rule_engine.dart';
import '../rules/path_utils.dart';

class LocalScanResult {
  const LocalScanResult({required this.entries, this.excludedFiles = 0});

  /// 相对路径（`/` 分隔）→ 条目；包含目录，调用方按需过滤。
  final Map<String, FsEntry> entries;

  final int excludedFiles;
}

/// 本地目录扫描（设计文档 §6.2）：流式遍历，应用排除规则，目录命中时
/// 仅在规则允许剪枝（无正则）时跳过整棵子树。
class LocalScanner {
  const LocalScanner();

  Future<LocalScanResult> scan(
    String root, {
    ExcludeRuleEngine? excludes,
    bool Function()? isCancelled,
  }) async {
    final directory = Directory(root);
    if (!await directory.exists()) {
      throw AppError(
        AppErrorCategory.config,
        code: 'local.notFound',
        message: 'Local root not found: $root',
      );
    }

    final rootPrefix = root.replaceAll(RegExp(r'[\\/]+$'), '');
    final entries = <String, FsEntry>{};
    var excludedFiles = 0;
    var processed = 0;
    final pending = <String>[''];

    while (pending.isNotEmpty) {
      if (isCancelled?.call() ?? false) {
        throw const AppError(AppErrorCategory.cancelled, code: 'run.cancelled');
      }
      final relDir = pending.removeLast();
      final dir = relDir.isEmpty ? directory : Directory('$rootPrefix/$relDir');
      final List<FileSystemEntity> children;
      try {
        children = await dir.list(followLinks: false).toList();
      } on FileSystemException catch (error) {
        throw _ioError(error, relDir);
      }

      for (final child in children) {
        // 每处理若干条就让出一次事件循环：超大目录（几万个文件）逐条 stat
        // 会把主 isolate 的微任务队列塞满，界面就变成「未响应」。
        if (++processed % 400 == 0) {
          await Future<void>.delayed(Duration.zero);
        }
        final relPath = PathUtils.normalize(
          child.path.substring(rootPrefix.length),
        );
        if (relPath.isEmpty) continue;

        if (child is Directory) {
          final decision = excludes?.evaluate(relPath, isDir: true);
          if (decision != null && decision.excluded) {
            if (excludes!.canPruneDirectories) continue;
            pending.add(relPath);
            continue;
          }
          entries[relPath] = FsEntry(path: relPath, isDirectory: true);
          pending.add(relPath);
          continue;
        }
        if (child is! File) continue;

        if (excludes?.evaluate(relPath, isDir: false).excluded ?? false) {
          excludedFiles++;
          continue;
        }
        try {
          final stat = await child.stat();
          entries[relPath] = FsEntry(
            path: relPath,
            isDirectory: false,
            size: stat.size,
            modified: stat.modified,
          );
        } on FileSystemException catch (error) {
          throw _ioError(error, relPath);
        }
      }
    }

    return LocalScanResult(entries: entries, excludedFiles: excludedFiles);
  }

  AppError _ioError(FileSystemException error, String path) {
    final code = error.osError?.errorCode;
    final category = code == 5 || code == 13
        ? AppErrorCategory.permission
        : AppErrorCategory.disk;
    return AppError(
      category,
      code: 'local.read',
      message: '${error.message}: $path',
    );
  }
}
