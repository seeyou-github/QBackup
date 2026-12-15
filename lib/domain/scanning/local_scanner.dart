import 'dart:io';
import 'dart:isolate';

import '../../core/errors/app_error.dart';
import '../../platform/android_storage.dart';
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
    await _ensureAndroidStorageAccess();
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

  /// 只画树用的快速扫描：一次递归列举，不逐文件 `stat()`、也不按排除规则剪枝。
  ///
  /// 编辑器/设置页的树只关心「有哪些目录和文件」，大小与 mtime 一个都没用到；
  /// 而 Windows 上逐文件 stat 是打开大目录最慢的一环（4.3 万条目实测 6.4s →
  /// 0.6s）。排除规则不在这里剪枝：树的 [SelectionTree.build] 会把命中规则的
  /// 节点标灰，剪枝只会省下扫描时间，不影响正确性。
  Future<Map<String, FsEntry>> scanTree(String root) async {
    await _ensureAndroidStorageAccess();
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
    try {
      await for (final entity in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        final relPath = PathUtils.normalize(
          entity.path.substring(rootPrefix.length),
        );
        if (relPath.isEmpty) continue;
        entries[relPath] = FsEntry(
          path: relPath,
          isDirectory: entity is Directory,
        );
      }
    } on FileSystemException catch (error) {
      throw _ioError(error, rootPrefix);
    }
    return entries;
  }

  /// 只列一级子项（不递归、不 `stat()`），返回按名称排好序的相对路径。
  ///
  /// 详情页进页面时要先摆出「待扫描」的占位行，等不及整棵树扫完；Windows 上
  /// 列一个目录是毫秒级，而逐文件 `stat()` 才是慢的那一环。列不出来（目录
  /// 不存在/没权限）时返回空——真正的错误交给 [scanParallel] 抛，别在这里
  /// 把「拿不到占位行」升级成页面错误。
  Future<List<String>> listTopLevels(String root) async {
    await _ensureAndroidStorageAccess();
    final directory = Directory(root);
    if (!await directory.exists()) return const [];
    final rootPrefix = root.replaceAll(RegExp(r'[\\/]+$'), '');
    final names = <String>[];
    try {
      await for (final child in directory.list(followLinks: false)) {
        final relPath = PathUtils.normalize(
          child.path.substring(rootPrefix.length),
        );
        if (relPath.isEmpty) continue;
        names.add(relPath);
      }
    } on FileSystemException {
      return const [];
    }
    return names..sort();
  }

  /// 只列一级子项（目录 + 文件），按名称排好序；文件顺手带上大小与修改时间。
  ///
  /// 压缩任务的一行 = 一级子文件夹（压成 zip）或根目录下的散文件（不压缩、
  /// 直接同步到保存文件夹），两者都要先出现在详情页的占位行里，所以一次列全，
  /// 免得调用方为了判断类型再逐个 stat。一级子项通常只有几十个，stat 这点开销
  /// 可以忽略；[listTopLevels] 那种不 stat 的版本留给只关心名字的场景。
  Future<List<FsEntry>> listTopLevelItems(String root) async {
    await _ensureAndroidStorageAccess();
    final directory = Directory(root);
    if (!await directory.exists()) return const [];
    final rootPrefix = root.replaceAll(RegExp(r'[\\/]+$'), '');
    final items = <FsEntry>[];
    try {
      await for (final child in directory.list(followLinks: false)) {
        final relPath = PathUtils.normalize(
          child.path.substring(rootPrefix.length),
        );
        if (relPath.isEmpty) continue;
        if (child is Directory) {
          items.add(FsEntry(path: relPath, isDirectory: true));
          continue;
        }
        if (child is! File) continue;
        try {
          final stat = await child.stat();
          items.add(
            FsEntry(
              path: relPath,
              isDirectory: false,
              size: stat.size,
              modified: stat.modified,
            ),
          );
        } on FileSystemException {
          // 单个散文件 stat 不出来（被占用/没权限）：当它不存在，
          // 不要让一次读不到就让整张表出不来。
          continue;
        }
      }
    } on FileSystemException {
      return const [];
    }
    return items..sort((a, b) => a.path.compareTo(b.path));
  }

  /// 并行扫描：一级子目录摊到多个 isolate 上，各自用**同步** IO 遍历子树。
  ///
  /// 详情页比对需要每个文件的大小与修改时间，没法像 [scanTree] 那样跳过
  /// `stat()`；但「谁来 stat」可以摊开——Windows 上逐个 `await file.stat()`
  /// 是线程池往返，3.4 万文件实测 5.2s；8 个 isolate 各跑 `statSync()` 只要
  /// 0.9s（同步 IO 在独立 isolate 里跑，不会卡界面）。
  ///
  /// 不应用排除规则：规则引擎带闭包/引用，不保证能跨 isolate 传递，调用方
  /// 本来也是把规则交给计划器判断。
  Future<LocalScanResult> scanParallel(String root, {int? workers}) async {
    await _ensureAndroidStorageAccess();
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
    final tops = <String>[];

    // 顶层只列一次：目录留作并行单元，根目录下的散文件自己 stat。
    await for (final child in directory.list(followLinks: false)) {
      final relPath = PathUtils.normalize(
        child.path.substring(rootPrefix.length),
      );
      if (relPath.isEmpty) continue;
      if (child is Directory) {
        entries[relPath] = FsEntry(path: relPath, isDirectory: true);
        tops.add(relPath);
        continue;
      }
      if (child is! File) continue;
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

    if (tops.isEmpty) return LocalScanResult(entries: entries);

    final workerCount = (workers ?? Platform.numberOfProcessors).clamp(1, 8);
    // 一级目录比 worker 还少时按实际数量开，别起一堆空转的 isolate。
    final bucketCount = tops.length < workerCount ? tops.length : workerCount;
    final buckets = List.generate(bucketCount, (_) => <String>[]);
    for (var index = 0; index < tops.length; index++) {
      buckets[index % bucketCount].add(tops[index]);
    }

    final partials = await Future.wait<Map<String, FsEntry>>([
      for (final bucket in buckets)
        Isolate.run(() => _scanSubtreesSync(rootPrefix, bucket)),
    ]);
    for (final partial in partials) {
      entries.addAll(partial);
    }
    return LocalScanResult(entries: entries);
  }

  AppError _ioError(FileSystemException error, String path) =>
      _ioErrorFor(error, path);
}

/// Android 上扫描共享存储前确保已拿到存储权限。
///
/// 未授权时部分系统会返回空目录而不是抛权限错误，导致快照被写成空表、
/// 差异页误判「没有变化」；这里在缺失时拉起系统授权页，拒绝则明确报错。
Future<void> _ensureAndroidStorageAccess() async {
  if (!Platform.isAndroid) return;
  if (await hasAndroidStorageAccess()) return;
  if (await requestAndroidStorageAccess()) return;
  throw const AppError(AppErrorCategory.permission, code: 'storage.permission');
}

/// [LocalScanner.scanParallel] 的 worker：同步遍历若干子树。
///
/// 必须是顶层函数——`Isolate.run` 只保证顶层/静态入口和可发送的参数能过去。
/// 用 `listSync`/`statSync` 是故意的：多线程已经在 isolate 这一层了，同步
/// 调用省掉每次 stat 的线程池往返，代价只是阻塞 worker 自己。
Map<String, FsEntry> _scanSubtreesSync(String rootPrefix, List<String> tops) {
  final entries = <String, FsEntry>{};
  final pending = <String>[...tops];
  while (pending.isNotEmpty) {
    final relDir = pending.removeLast();
    final List<FileSystemEntity> children;
    try {
      children = Directory('$rootPrefix/$relDir').listSync(followLinks: false);
    } on FileSystemException catch (error) {
      throw _ioErrorFor(error, relDir);
    }
    for (final child in children) {
      final relPath = PathUtils.normalize(
        child.path.substring(rootPrefix.length),
      );
      if (relPath.isEmpty) continue;
      if (child is Directory) {
        entries[relPath] = FsEntry(path: relPath, isDirectory: true);
        pending.add(relPath);
        continue;
      }
      if (child is! File) continue;
      try {
        final stat = child.statSync();
        entries[relPath] = FsEntry(
          path: relPath,
          isDirectory: false,
          size: stat.size,
          modified: stat.modified,
        );
      } on FileSystemException catch (error) {
        throw _ioErrorFor(error, relPath);
      }
    }
  }
  return entries;
}

/// 把文件系统异常折成 [AppError]；顶层函数，供 worker isolate 复用。
AppError _ioErrorFor(FileSystemException error, String path) {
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
