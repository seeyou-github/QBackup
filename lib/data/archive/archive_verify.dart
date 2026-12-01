import 'dart:io';

import 'package:archive/archive.dart';

import '../../core/errors/app_error.dart';
import '../../domain/models/archive.dart';
import 'counting_streams.dart';

/// 把 `archive` 的异常与文件系统异常统一映射为 [AppError]（§6.7「错误映射」）。
AppError mapArchiveError(Object error, {String? path}) {
  if (error is AppError) return error;

  if (error is ArchivePasswordException) {
    return AppError(
      AppErrorCategory.auth,
      code: 'archive.password',
      message: path == null ? null : '口令错误: $path',
    );
  }
  if (error is ArchiveMacException) {
    return AppError(
      AppErrorCategory.integrity,
      code: 'archive.mac',
      message: path == null ? null : 'MAC 校验失败: $path',
    );
  }
  if (error is ArchiveChecksumException) {
    return AppError(
      AppErrorCategory.integrity,
      code: 'archive.crc',
      message: path == null ? null : 'CRC 校验失败: $path',
    );
  }
  if (error is ArchiveException) {
    return AppError(
      AppErrorCategory.archive,
      code: 'archive.corrupt',
      message: error.message,
    );
  }
  if (error is FileSystemException) {
    final code = error.osError?.errorCode;
    final category = code == 5 || code == 13
        ? AppErrorCategory.permission
        : AppErrorCategory.disk;
    return AppError(
      category,
      code: 'archive.io',
      message: '${error.message}: ${path ?? error.path ?? ''}',
    );
  }
  return AppError(
    AppErrorCategory.internal,
    code: 'archive.failed',
    message: error.toString(),
  );
}

/// 全量解码校验：逐条目强制解码并丢弃结果，比对 CRC（加密包同时校验 AES MAC）。
///
/// `ZipDecoder.decodeStream` 只解析中央目录，条目内容是惰性的；
/// 必须逐条 `writeContent` 才会真正解码并校验，否则等于没校验。
///
/// 校验不通过时抛 [AppError]（integrity / auth），不做静默降级。
Future<void> verifyZip(String zipPath, {String? password}) async {
  final file = File(zipPath);
  if (!await file.exists()) {
    throw AppError(
      AppErrorCategory.disk,
      code: 'archive.missing',
      message: zipPath,
    );
  }

  final input = InputFileStream(zipPath);
  try {
    final archive = ZipDecoder().decodeStream(
      input,
      verify: true,
      password: password,
      throwOnError: true,
    );
    final sink = NullOutputStream();
    for (final entry in archive) {
      if (entry.isFile) {
        entry.writeContent(sink, freeMemory: true);
      }
    }
  } catch (error) {
    throw mapArchiveError(error, path: zipPath);
  } finally {
    try {
      input.closeSync();
    } catch (_) {
      // 关闭失败不影响校验结论。
    }
  }
}

/// 读取 zip 条目清单（只解析中央目录，不解码内容）。
Future<List<ArchiveEntry>> listZip(String zipPath, {String? password}) async {
  final input = InputFileStream(zipPath);
  try {
    final archive = ZipDecoder().decodeStream(
      input,
      password: password,
      throwOnError: true,
    );
    return [
      for (final entry in archive)
        ArchiveEntry(
          name: entry.name,
          size: entry.size,
          // archive 不直接暴露压缩后大小，从原始内容长度取。
          compressedSize: entry.rawContent?.length ?? entry.size,
          isDirectory: entry.isDirectory,
        ),
    ];
  } catch (error) {
    throw mapArchiveError(error, path: zipPath);
  } finally {
    try {
      input.closeSync();
    } catch (_) {}
  }
}

/// 解压到 [destDir]，拒绝越界路径（zip slip 防护）。
Future<void> extractZip(
  String zipPath,
  String destDir, {
  String? password,
}) async {
  final root = Directory(destDir);
  await root.create(recursive: true);
  final rootPath = root.absolute.path;

  final input = InputFileStream(zipPath);
  try {
    final archive = ZipDecoder().decodeStream(
      input,
      verify: true,
      password: password,
      throwOnError: true,
    );

    for (final entry in archive) {
      final target = _resolveInside(rootPath, entry.name);
      if (target == null) {
        throw AppError(
          AppErrorCategory.integrity,
          code: 'archive.unsafe_path',
          message: entry.name,
        );
      }

      if (entry.isDirectory) {
        await Directory(target).create(recursive: true);
        continue;
      }

      final file = File(target);
      await file.parent.create(recursive: true);
      final output = OutputFileStream(target);
      try {
        // 流式解压 + CRC 校验，不把整文件读进内存。
        entry.writeContent(output, freeMemory: true);
        output.closeSync();
      } catch (_) {
        try {
          output.closeSync();
        } catch (_) {}
        rethrow;
      }
    }
  } catch (error) {
    throw mapArchiveError(error, path: zipPath);
  } finally {
    try {
      input.closeSync();
    } catch (_) {}
  }
}

/// 把归档内条目名解析为 [rootPath] 内的绝对路径；越界返回 null。
String? _resolveInside(String rootPath, String entryName) {
  final normalized = entryName.replaceAll('\\', '/');
  if (normalized.startsWith('/') || normalized.contains(':')) return null;
  final segments = <String>[];
  for (final part in normalized.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (segments.isEmpty) return null;
      segments.removeLast();
      continue;
    }
    segments.add(part);
  }
  if (segments.isEmpty) return null;
  final separator = Platform.pathSeparator;
  return '$rootPath$separator${segments.join(separator)}';
}
