import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/app_paths.dart';
import '../../core/errors/app_error.dart';
import '../../domain/backup/bundle.dart';
import 'bundle_zip.dart';
import 'webdav_backup.dart';

/// 本地导出/导入目录（设计文档 §6.10 第 4 条）。
///
/// 真正的读写位置由用户在系统对话框里选（「另存为」/「打开文件」），这里只管
/// 对话框的起始目录与包清单。**不在系统下载目录里建 `QBackup` 文件夹**：
/// 应用除了自己的 `AppData` 和用户选定的路径，不往别处写任何东西。
class LocalBundleStore {
  LocalBundleStore({required this.directory});

  final Directory directory;

  /// 对话框起始目录：`AppData/temp/exports`。
  ///
  /// 这里不放用户产物：导出的包写到用户在「另存为」里选的位置。
  static Future<Directory> resolveDefault() => AppPaths.exports();

  Future<Directory> _ensure() async {
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  /// 写出一份备份包；返回条目（path 为本地绝对路径）。
  ///
  /// 传 [path] 时写到用户选定的位置（系统「另存为」）；没给路径才落到
  /// `AppData/temp/exports`——那是应用自己的目录，不会写到用户的下载目录。
  Future<BackupEntry> export(
    BackupBundle bundle, {
    String? password,
    String? path,
  }) async {
    final dir = path == null ? await _ensure() : directory;
    // 远端名带冒号，本地文件名不允许，统一换成 `-`。
    final name = WebDavBackupStore.localNameFor(
      WebDavBackupStore.fileNameFor(
        platform: bundle.manifest.platform,
        at: bundle.manifest.exportedAt,
      ),
    );
    final bytes = BundleZip.encode(bundle.encodeFiles(), password: password);
    final file = File(path ?? p.join(dir.path, name));
    await file.writeAsBytes(bytes, flush: true);
    return BackupEntry(
      name: name,
      path: file.path,
      size: bytes.length,
      modified: await file.lastModified(),
      platform: bundle.manifest.platform,
      exportedAt: bundle.manifest.exportedAt,
    );
  }

  /// 列出目录里可导入的包，最新在前。
  Future<List<BackupEntry>> list() async {
    final dir = directory;
    if (!await dir.exists()) return const [];
    final entries = <BackupEntry>[];
    await for (final item in dir.list(followLinks: false)) {
      if (item is! File) continue;
      final name = p.basename(item.path);
      if (!name.toLowerCase().endsWith('.zip')) continue;
      final stat = await item.stat();
      final parsed = WebDavBackupStore.parseName(
        name: name,
        path: item.path,
        size: stat.size,
        modified: stat.modified,
      );
      if (parsed != null) entries.add(parsed);
    }
    entries.sort((a, b) => b.sortKey.compareTo(a.sortKey));
    return entries;
  }

  Future<BackupBundle> read(BackupEntry entry, {String? password}) =>
      readPath(entry.path, password: password);

  /// 直接按路径读包（系统「打开文件」选中的任意位置）。
  Future<BackupBundle> readPath(String path, {String? password}) async {
    final file = File(path);
    if (!await file.exists()) {
      throw const AppError(
        AppErrorCategory.config,
        code: 'backup.file.missing',
      );
    }
    return BackupBundle.decode(
      BundleZip.decode(await file.readAsBytes(), password: password),
    );
  }

  Future<void> delete(BackupEntry entry) async {
    final file = File(entry.path);
    if (await file.exists()) await file.delete();
  }
}
