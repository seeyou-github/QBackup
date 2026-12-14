import 'dart:io';

import 'package:archive/archive.dart';

import '../../core/errors/app_error.dart';
import '../../domain/models/archive.dart';
import '../../domain/models/compress_config.dart';
import '../../domain/models/task.dart';
import '../verify/hash.dart';
import 'archive_verify.dart';
import 'counting_streams.dart';

/// 压缩等级 → `archive` 的 deflate 等级（设计文档 §6.7「等级映射」）。
///
/// `archive` 默认是 `bestSpeed`，必须显式传等级，否则 normal/max 都退化。
int deflateLevelFor(CompressionLevel level) => switch (level) {
  CompressionLevel.store => DeflateLevel.none,
  CompressionLevel.fast => DeflateLevel.bestSpeed,
  CompressionLevel.normal => DeflateLevel.defaultCompression,
  CompressionLevel.max => DeflateLevel.bestCompression,
};

/// 一次压缩作业的结果。
class ZipWriteOutcome {
  const ZipWriteOutcome({
    required this.path,
    required this.bytes,
    required this.entryCount,
    required this.storedEntries,
    this.sha256,
  });

  /// 最终产物路径（已从 `.partial` 重命名）。
  final String path;

  /// 产物字节数。
  final int bytes;

  final int entryCount;

  /// 走直存（不再 deflate）的条目数，便于诊断直存优化是否生效。
  final int storedEntries;

  /// 产物 sha256；未做校验时为 null。
  final String? sha256;
}

/// zip 写入器：纯同步 IO，可在后台 Isolate 中直接运行。
///
/// 只负责「把条目列表压成一个 zip 并校验」，不关心计划、排除规则与上传；
/// 这些属于 [CompressPlanner] 与压缩运行编排的职责。
class ZipWriter {
  ZipWriter({
    required this.onProgress,
    this.isCancelled,
    this.progressInterval = const Duration(milliseconds: 250),
    this.cancelCheckBytes = 4 << 20,
  });

  /// 进度回调（已按 [progressInterval] 节流，条目完成时强制上报一次）。
  final void Function(ArchiveProgress progress) onProgress;

  /// 取消判定；每读满 [cancelCheckBytes] 字节检查一次。
  final bool Function()? isCancelled;

  final Duration progressInterval;

  /// 设计文档 §6.7：每 4MB 检查取消令牌。
  final int cancelCheckBytes;

  /// 写入 zip 并（可选）全量解码校验，成功后把 `.partial` 原子重命名为最终名。
  ///
  /// 任一步失败都会删除 `.partial`，不会留下半成品。
  Future<ZipWriteOutcome> write(ZipRequest request) async {
    final partialPath = '${request.outputPath}.partial';
    final partialFile = File(partialPath);
    await partialFile.parent.create(recursive: true);
    if (await partialFile.exists()) {
      await partialFile.delete();
    }

    final totalInput = request.totalInputBytes;
    final filesTotal = request.entries.length;
    var overallBytes = 0;
    var filesDone = 0;
    var storedEntries = 0;

    final stopwatch = Stopwatch()..start();
    var lastEmitMs = -1 << 30;

    void emit(
      ArchivePhase phase,
      String entryName,
      int entryBytes,
      int entryTotal, {
      bool force = false,
    }) {
      final nowMs = stopwatch.elapsedMilliseconds;
      if (!force && nowMs - lastEmitMs < progressInterval.inMilliseconds) {
        return;
      }
      lastEmitMs = nowMs;
      onProgress(
        ArchiveProgress(
          phase: phase,
          entryName: entryName,
          entryBytes: entryBytes,
          entryTotal: entryTotal,
          overallBytes: overallBytes,
          totalInputBytes: totalInput,
          filesDone: filesDone,
          filesTotal: filesTotal,
        ),
      );
    }

    void checkCancelled() {
      if (isCancelled?.call() ?? false) {
        throw const AppError(AppErrorCategory.cancelled, code: 'run.cancelled');
      }
    }

    emit(ArchivePhase.compress, '', 0, 0, force: true);

    OutputFileStream? output;
    try {
      output = OutputFileStream(partialPath);
      final encoder = ZipEncoder(password: request.password, streamed: true);
      encoder.startEncode(output, level: deflateLevelFor(request.level));

      for (final plan in request.entries) {
        checkCancelled();

        // 目录条目（空文件夹占位）：没有内容可读，直接写一个目录项，
        // 解压时据此还原空目录，而不是得到一个什么都没有的 zip。
        if (plan.isDirectory) {
          encoder.add(ArchiveFile.directory(plan.entryName), autoClose: true);
          filesDone++;
          emit(ArchivePhase.compress, plan.entryName, 0, 0, force: true);
          continue;
        }

        var entryBytes = 0;
        var sinceCancelCheck = 0;
        final source = CountingInputStream(
          _openSource(plan),
          onBytes: (delta) {
            entryBytes += delta;
            overallBytes += delta;
            sinceCancelCheck += delta;
            if (sinceCancelCheck >= cancelCheckBytes) {
              sinceCancelCheck = 0;
              checkCancelled();
            }
            emit(ArchivePhase.compress, plan.entryName, entryBytes, plan.size);
          },
        );

        final entry = ArchiveFile.stream(plan.entryName, source);
        final modified = plan.modifiedAt;
        if (modified != null) {
          entry.lastModTime = modified.millisecondsSinceEpoch ~/ 1000;
        }

        // 已压缩类型直存：必须显式指定 CompressionType.none。
        // 只把 level 设为 0 仍会走 deflate 帧，产物反而多出 5 字节。
        if (plan.store || request.level == CompressionLevel.store) {
          entry.compression = CompressionType.none;
          storedEntries++;
        }

        try {
          encoder.add(entry, autoClose: true);
        } on FileSystemException catch (error) {
          // 读到一半被删/被锁（Windows 的共享冲突、文件消失）：带上源文件路径
          // 往上抛。整包会因此作废，但用户至少要能看出是哪个文件坏了事。
          throw AppError(
            AppErrorCategory.disk,
            code: 'archive.io',
            message: error.osError?.message ?? error.message,
            path: plan.srcPath,
          );
        }

        filesDone++;
        emit(
          ArchivePhase.compress,
          plan.entryName,
          entryBytes,
          plan.size,
          force: true,
        );
      }

      encoder.endEncode();
      output.closeSync();
      output = null;

      checkCancelled();

      String? sha256;
      if (request.verifyAfterWrite) {
        emit(ArchivePhase.verify, '', overallBytes, totalInput, force: true);
        await verifyZip(partialPath, password: request.password);
        sha256 = await hashFile(partialPath, ChecksumPolicy.sha256);
      }

      final target = File(request.outputPath);
      if (await target.exists()) {
        await target.delete();
      }
      final renamed = await partialFile.rename(request.outputPath);
      final size = await renamed.length();

      onProgress(
        ArchiveProgress(
          phase: ArchivePhase.done,
          entryName: '',
          entryBytes: 0,
          entryTotal: 0,
          overallBytes: totalInput,
          totalInputBytes: totalInput,
          filesDone: filesTotal,
          filesTotal: filesTotal,
        ),
      );

      return ZipWriteOutcome(
        path: request.outputPath,
        bytes: size,
        entryCount: filesTotal,
        storedEntries: storedEntries,
        sha256: sha256,
      );
    } catch (_) {
      try {
        output?.closeSync();
      } catch (_) {}
      await _deleteQuietly(partialFile);
      rethrow;
    } finally {
      stopwatch.stop();
    }
  }

  /// 打开源文件；打不开就把「哪个文件、为什么」一起报上去。
  ///
  /// Windows 上被别的进程独占的文件会抛共享冲突（错误码 32），只报「读盘
  /// 失败」等于什么都没说——用户需要知道是哪个文件挡住了这次压缩。
  static InputFileStream _openSource(ZipEntryPlan plan) {
    try {
      return InputFileStream(plan.srcPath);
    } on FileSystemException catch (error) {
      throw AppError(
        AppErrorCategory.disk,
        code: 'archive.io',
        message: error.osError?.message ?? error.message,
        path: plan.srcPath,
      );
    }
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // 清理失败不覆盖原始错误。
    }
  }
}
