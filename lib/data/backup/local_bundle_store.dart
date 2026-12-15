import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/errors/app_error.dart';
import '../../domain/backup/bundle.dart';
import '../../platform/android_document.dart';
import 'bundle_zip.dart';
import 'webdav_backup.dart';

/// 本地备份包的读写（设计文档 §6.10 第 4 条）。
///
/// **没有默认导出目录**：位置一律由用户在系统对话框里选（「另存为」/「打开
/// 文件」）。应用不扫描任何目录、不创建任何用户目录，也不会在「下载」里建
/// `QBackup` 文件夹——除了自己的 `AppData` 和用户选定的路径，哪都不写。
class LocalBundleStore {
  const LocalBundleStore();

  /// 写出一份备份包到 [path]（用户在「另存为」里选的目标文件）。
  ///
  /// 目录由对话框保证存在，这里**不调用 create**：多建一层父目录就等于在用户
  /// 没选的地方造文件夹。
  Future<BackupEntry> export(
    BackupBundle bundle, {
    required String path,
    String? password,
  }) async {
    final bytes = BundleZip.encode(bundle.encodeEntries(), password: password);
    // Android SAF 返回的是 content:// URI，不能直接用 dart:io File 写。
    if (path.startsWith('content://')) {
      await writeAndroidDocument(path, bytes);
      final decoded = Uri.decodeComponent(path.split('/').last);
      final name = decoded.split('/').last.split(':').last;
      return BackupEntry(
        name: name.isEmpty ? 'backup.zip' : name,
        path: path,
        size: bytes.length,
        modified: DateTime.now().toUtc(),
        platform: bundle.manifest.platform,
        exportedAt: bundle.manifest.exportedAt,
      );
    }
    final file = File(path);
    await file.writeAsBytes(bytes, flush: true);
    return BackupEntry(
      name: p.basename(path),
      path: file.path,
      size: bytes.length,
      modified: await file.lastModified(),
      platform: bundle.manifest.platform,
      exportedAt: bundle.manifest.exportedAt,
    );
  }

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
}
