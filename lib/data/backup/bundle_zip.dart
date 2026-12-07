import 'package:archive/archive.dart';

import '../../core/errors/app_error.dart';

/// 备份包的 zip 容器（设计文档 §6.10）：包内只有几个小 JSON，直接内存编解码。
///
/// 与压缩模式的产物 zip 不同，这里不做流式与进度——单包通常只有几十 KB，
/// 但支持可选 AES-256 口令（WinZip AE-1，与压缩包同一实现）。
class BundleZip {
  const BundleZip._();

  /// 打包。条目名固定为 `/` 分隔的纯文件名，不含目录层级。
  ///
  /// 收 `Iterable<MapEntry>` 而不是 Map：上游的 [BackupBundle.encodeEntries]
  /// 是惰性序列，快照动辄十几 MB，不必先攒成一整张表再交过来。
  static List<int> encode(
    Iterable<MapEntry<String, List<int>>> files, {
    String? password,
  }) {
    final archive = Archive();
    for (final entry in files) {
      archive.addFile(ArchiveFile.bytes(entry.key, entry.value));
    }
    return ZipEncoder(password: password).encodeBytes(archive);
  }

  /// 解包。口令错误与 MAC 不符分别映射为 `auth` 与 `integrity`，
  /// 与压缩包的判定口径一致（设计文档 §6.7、§11）。
  static Map<String, List<int>> decode(List<int> bytes, {String? password}) {
    // `archive` 对完全不是 zip 的字节不会报错，只会解出空归档，
    // 所以先看签名再解码，避免把「用户选错文件」误报成「空包」。
    if (!_looksLikeZip(bytes)) {
      throw const AppError(AppErrorCategory.config, code: 'bundle.zip.invalid');
    }

    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes, password: password);
    } on ArchivePasswordException {
      throw const AppError(AppErrorCategory.auth, code: 'bundle.password');
    } on ArchiveMacException {
      throw const AppError(AppErrorCategory.integrity, code: 'bundle.mac');
    } on Object catch (error) {
      throw _invalid(error);
    }

    final files = <String, List<int>>{};
    try {
      for (final file in archive.files) {
        if (!file.isFile) continue;
        // 只接受包根下的普通条目：带目录的条目说明不是我们写的包。
        if (file.name.contains('/') || file.name.contains(r'\')) continue;
        files[file.name] = file.readBytes() ?? const [];
      }
    } on ArchivePasswordException {
      // 口令校验发生在解压条目时（惰性），不在 decodeBytes 阶段。
      throw const AppError(AppErrorCategory.auth, code: 'bundle.password');
    } on ArchiveMacException {
      throw const AppError(AppErrorCategory.integrity, code: 'bundle.mac');
    } on Object catch (error) {
      throw _invalid(error);
    }
    if (files.isEmpty) {
      throw const AppError(AppErrorCategory.config, code: 'bundle.zip.empty');
    }
    return files;
  }

  static AppError _invalid(Object error) => AppError(
    AppErrorCategory.config,
    code: 'bundle.zip.invalid',
    message: error.runtimeType.toString(),
  );

  static bool _looksLikeZip(List<int> bytes) =>
      bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;
}
