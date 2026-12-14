import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/models/remote.dart';
import '../../domain/models/remote_capabilities.dart';
import '../../domain/models/remote_entry.dart';
import '../../domain/services/remote_service.dart';

/// 「本地设备」后端：把本机文件夹当成一个远端来用（本地→本地复制/同步）。
///
/// 存在的意义是让整条流水线（差异、传输、校验、压缩）完全不感知目标类型：
/// 它们只跟 [RemoteService] 打交道，这里用文件系统实现同一组语义。
///
/// 路径约定：`cfg.local.rootPath` 是目标根目录，流水线传进来的一般是相对根的
/// 子路径；但任务里的 `remote.path` 本身就是绝对目标目录，所以这里同时接受
/// 绝对路径——只要它没跑出根目录。
class LocalRemoteService
    implements
        RemoteService,
        RemoteFileRemover,
        RemoteFileMover,
        RemoteFileCopier,
        RemoteRangeReader {
  LocalRemoteService();

  String _root(RemoteConfig cfg) {
    final root = cfg.local?.rootPath.trim() ?? '';
    if (root.isEmpty) {
      throw AppError(
        AppErrorCategory.config,
        code: 'local.root.missing',
        message: 'Local target has no root path',
      );
    }
    return root;
  }

  /// 把路径解析成绝对文件系统路径，并挡住 `..` 越界。
  String _resolve(RemoteConfig cfg, String path) {
    final root = _absolute(_root(cfg).replaceAll('\\', '/'));
    final raw = path.trim().replaceAll('\\', '/');
    final target = _isAbsolute(raw) ? _absolute(raw) : _absolute('$root/$raw');
    if (target != root && !target.startsWith('$root/')) {
      throw const AppError(
        AppErrorCategory.config,
        code: 'local.path.traversal',
        message: 'Path escapes the local target root',
      );
    }
    return target.replaceAll('/', Platform.pathSeparator);
  }

  static bool _isAbsolute(String path) =>
      path.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(path);

  /// 归一化成 `D:/a/b` 或 `/a/b` 形式：吃掉 `.`、`..` 与多余分隔符。
  static String _absolute(String path) {
    final hasDrive = RegExp(r'^[A-Za-z]:').hasMatch(path);
    final drive = hasDrive ? path.substring(0, 2) : '';
    final segments = <String>[];
    for (final segment in path.substring(hasDrive ? 2 : 0).split('/')) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') {
        if (segments.isNotEmpty) segments.removeLast();
        continue;
      }
      segments.add(segment);
    }
    final body = segments.join('/');
    return hasDrive ? '$drive/$body' : '/$body';
  }

  static String _normalize(String path) => path
      .trim()
      .replaceAll('\\', '/')
      .split('/')
      .where((segment) => segment.isNotEmpty && segment != '.')
      .join('/');

  @override
  Future<RemoteCapabilities> capabilities(RemoteConfig cfg) async =>
      const RemoteCapabilities(
        canWrite: true,
        davClasses: ['1'],
        server: 'local',
      );

  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) async {
    AppLogger.instance.debug('local', 'list', {'path': path});
    final dir = Directory(_resolve(cfg, path));
    if (!await dir.exists()) {
      throw AppError(
        AppErrorCategory.config,
        code: 'webdav.notFound',
        message: 'Local directory not found: $path',
      );
    }
    final entries = <RemoteEntry>[];
    await for (final entity in dir.list(followLinks: false)) {
      final name = entity.uri.pathSegments
          .where((segment) => segment.isNotEmpty)
          .last;
      final childPath = _normalize('$path/$name');
      final stat = await entity.stat();
      entries.add(
        RemoteEntry(
          path: childPath,
          isDirectory: stat.type == FileSystemEntityType.directory,
          size: stat.type == FileSystemEntityType.file ? stat.size : 0,
          modified: stat.modified,
          // Windows 上就是创建时间；其它平台是 inode 变更时间，作为「创建时间」
          // 的近似值显示，不影响任何基于 modified 的增量判断。
          created: stat.changed,
        ),
      );
    }
    return entries;
  }

  @override
  Future<void> mkdir(RemoteConfig cfg, String path) async {
    AppLogger.instance.debug('local', 'mkdir', {'path': path});
    await Directory(_resolve(cfg, path)).create(recursive: true);
  }

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
  }) async {
    // 本地目标走 `File.copy`（保留目标端时间戳、走系统级拷贝），拦不到读流，
    // 因此不提供 onSourceChunk：调用方会按「未收到字节」回退到整文件哈希。
    // 本地目标没有网络开销，多读一遍只在跨盘时多花一点 IO，不值得为此把
    // 拷贝换成手写流复制。
    AppLogger.instance.debug('local', 'upload', {
      'from': localPath,
      'to': remotePath,
    });
    final target = File(_resolve(cfg, remotePath));
    final done = () async {
      await target.parent.create(recursive: true);
      await File(localPath).copy(target.path);
      await _copyTimestamp(File(localPath), target);
    }();
    return TransferHandle(
      remotePath: remotePath,
      localPath: localPath,
      done: done,
    );
  }

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    AppLogger.instance.debug('local', 'download', {
      'from': remotePath,
      'to': localPath,
    });
    final source = File(_resolve(cfg, remotePath));
    final done = () async {
      final target = File(localPath);
      await target.parent.create(recursive: true);
      await source.copy(target.path);
      await _copyTimestamp(source, target);
    }();
    return TransferHandle(
      remotePath: remotePath,
      localPath: localPath,
      done: done,
    );
  }

  /// 复制后把 mtime 对齐到源文件。
  ///
  /// 备份工具必须保留时间戳：`File.copy` 写出的是「当前时间」，目标端于是
  /// 永远比源「新」，用户看到的修改时间全错，按 mtime 做的增量判断也会
  /// 每次都判成已修改。设置失败（权限、只读盘）不阻断传输，只留日志。
  static Future<void> _copyTimestamp(File source, File target) async {
    try {
      await target.setLastModified(await source.lastModified());
    } on FileSystemException catch (error) {
      AppLogger.instance.debug('local', 'mtime.failed', {
        'path': target.path,
        'error': error.message,
      });
    }
  }

  /// L3 抽样回读：本地目标直接按字节区间读文件，语义与 HTTP Range 一致。
  @override
  Future<List<int>> readRange(
    RemoteConfig cfg,
    String path,
    int offset,
    int length,
  ) async {
    final file = File(_resolve(cfg, path));
    final handle = await file.open();
    try {
      await handle.setPosition(offset);
      return await handle.read(length);
    } finally {
      await handle.close();
    }
  }

  @override
  Future<void> delete(RemoteConfig cfg, String path) async {
    AppLogger.instance.debug('local', 'delete', {'path': path});
    final target = _resolve(cfg, path);
    final file = File(target);
    if (await file.exists()) {
      await file.delete();
      return;
    }
    final dir = Directory(target);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  @override
  Future<void> move(RemoteConfig cfg, String from, String to) async {
    AppLogger.instance.debug('local', 'move', {'from': from, 'to': to});
    final source = _resolve(cfg, from);
    final target = _resolve(cfg, to);
    await Directory(target).parent.create(recursive: true);
    final file = File(source);
    if (await file.exists()) {
      await file.rename(target);
      return;
    }
    final dir = Directory(source);
    if (await dir.exists()) {
      await dir.rename(target);
    }
  }

  @override
  Future<void> copy(RemoteConfig cfg, String from, String to) async {
    AppLogger.instance.debug('local', 'copy', {'from': from, 'to': to});
    final source = _resolve(cfg, from);
    final target = _resolve(cfg, to);
    await Directory(target).parent.create(recursive: true);
    final file = File(source);
    if (await file.exists()) {
      await file.copy(target);
      return;
    }
    final dir = Directory(source);
    if (await dir.exists()) {
      await _copyTree(dir, Directory(target));
    }
  }

  Future<void> _copyTree(Directory source, Directory target) async {
    await target.create(recursive: true);
    await for (final entity in source.list(followLinks: false)) {
      final name = p.basename(entity.path);
      final destination = p.join(target.path, name);
      if (entity is Directory) {
        await _copyTree(entity, Directory(destination));
      } else if (entity is File) {
        await entity.copy(destination);
      }
    }
  }
}
