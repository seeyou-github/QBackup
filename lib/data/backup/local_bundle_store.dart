import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/errors/app_error.dart';
import '../../domain/backup/bundle.dart';
import 'bundle_zip.dart';
import 'webdav_backup.dart';

/// 本地导出/导入目录（设计文档 §6.10 第 4 条）。
///
/// 没有引入系统文件选择器依赖：导出写到用户可见目录（Windows 下载目录、
/// Android 外部目录），导入从同一目录列出候选包。这样两端行为一致、
/// 且不额外增加原生插件；需要「系统对话框选任意文件」时再换实现即可。
class LocalBundleStore {
  LocalBundleStore({required this.directory});

  final Directory directory;

  /// 导出目录：Windows 用下载目录，Android 用外部存储，其余退到文档目录。
  static Future<Directory> resolveDefault() async {
    if (Platform.isWindows) {
      try {
        final downloads = await getDownloadsDirectory();
        if (downloads != null) {
          return Directory(p.join(downloads.path, 'QBackup'));
        }
      } on Object {
        // 某些 Windows 环境拿不到下载目录，退回文档目录
      }
    }
    if (Platform.isAndroid) {
      try {
        final external = await getExternalStorageDirectory();
        if (external != null) {
          return Directory(p.join(external.path, 'QBackup'));
        }
      } on Object {
        // 忽略，退回文档目录
      }
    }
    final docs = await getApplicationDocumentsDirectory();
    return Directory(p.join(docs.path, 'QBackup'));
  }

  Future<Directory> _ensure() async {
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  /// 写出一份备份包；返回条目（path 为本地绝对路径）。
  ///
  /// 传 [path] 时写到用户选定的位置（系统「另存为」），否则落到默认导出目录。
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
