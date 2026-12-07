import 'dart:io';

import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../data/archive/archive_engine.dart';
import '../../data/local/compress_task_snapshot_store.dart';
import '../../data/verify/hash.dart';
import '../../domain/models/archive.dart';
import '../../domain/models/compress_config.dart';
import '../../domain/models/compress_task_snapshot.dart';
import '../../domain/models/fs_entry.dart';
import '../../domain/models/task.dart';
import '../../domain/planning/compress_task_planner.dart';
import '../../domain/planning/mtime.dart';
import '../../domain/run/cancellation.dart';

/// 单个一级子文件夹的执行结果。
class CompressItemResult {
  const CompressItemResult({
    required this.rootRelPath,
    required this.action,
    this.written = const [],
    this.archives = const [],
    this.deleted = const [],
    this.ok = true,
    this.errorCode,
  });

  final String rootRelPath;
  final CompressRowAction action;

  /// 本次生成的压缩包名。
  final List<String> written;

  /// 本次生成的压缩包（含大小/加密标记）。
  ///
  /// 详情页靠它在一行压完的瞬间就把「输出压缩包」列换成新包，不用等收尾的
  /// 全量重检。
  final List<SnapshotArchive> archives;

  /// 本次删掉的压缩包名。
  final List<String> deleted;

  final bool ok;
  final String? errorCode;
}

class CompressTaskRunResult {
  const CompressTaskRunResult({required this.items, this.cancelled = false});

  final List<CompressItemResult> items;
  final bool cancelled;

  List<CompressItemResult> get failed =>
      items.where((item) => !item.ok).toList();

  int get writtenCount =>
      items.fold(0, (sum, item) => sum + item.written.length);

  int get deletedCount =>
      items.fold(0, (sum, item) => sum + item.deleted.length);

  bool get ok => failed.isEmpty && !cancelled;
}

/// 压缩任务的执行器：只压缩、只删除本地压缩包，不做任何上传。
///
/// 每完成一行（压缩或删除）立刻把快照落盘——中途断电、取消、崩溃时，
/// 已经处理过的行不会在下次被误判成「需要重做」。
class LocalCompressRunService {
  LocalCompressRunService({required this.engine, required this.store});

  final ArchiveEngine engine;
  final CompressTaskSnapshotStore store;

  Future<CompressTaskRunResult> run({
    required Task task,
    required CompressTaskPlan plan,
    required Map<String, FsEntry> entries,
    required CompressTaskSnapshot snapshot,
    String? password,
    CancellationToken? cancel,
    void Function(int index, String rootRelPath)? onItemStart,
    void Function(int index, CompressItemResult result)? onItem,
    void Function(int index, ArchiveProgress progress, String name)?
    onArchiveProgress,
  }) async {
    final config = task.compress;
    if (config == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'compress.missing',
        message: '压缩任务缺少压缩配置',
      );
    }
    if (task.local.kind != LocalRootKind.path) {
      throw AppError(
        AppErrorCategory.config,
        code: 'run.localUnsupported',
        message: '压缩任务要求本地路径根（SAF 不受支持）',
      );
    }

    var current = snapshot;
    final results = <CompressItemResult>[];
    final targets = plan.workRows;
    await Directory(config.outputPath).create(recursive: true);

    try {
      for (var index = 0; index < targets.length; index++) {
        final row = targets[index];
        cancel?.throwIfCancelled();
        onItemStart?.call(index, row.rootRelPath);
        try {
          switch (row.action) {
            case CompressRowAction.none:
              continue;
            case CompressRowAction.deleteArchive:
              final deleted = await _deleteArchives(config, row);
              current = _removeRoot(current, row.rootRelPath);
              await store.save(task.id, current);
              final result = CompressItemResult(
                rootRelPath: row.rootRelPath,
                action: row.action,
                deleted: deleted,
              );
              results.add(result);
              onItem?.call(index, result);
            case CompressRowAction.compress:
            case CompressRowAction.recompress:
              final outcome = await _compressRow(
                task: task,
                config: config,
                row: row,
                entries: entries,
                snapshot: current,
                password: password,
                cancel: cancel,
                index: index,
                onArchiveProgress: onArchiveProgress,
              );
              current = outcome.snapshot;
              // 每完成一行就落盘：快照是「哪些行已经处理过」的唯一依据。
              await store.save(task.id, current);
              results.add(outcome.result);
              onItem?.call(index, outcome.result);
          }
        } on AppError catch (error) {
          if (error.category == AppErrorCategory.cancelled) rethrow;
          AppLogger.instance.warn('compress', 'task.itemFailed', {
            'taskId': task.id,
            'root': row.rootRelPath,
            'code': error.code ?? '',
            'message': error.message ?? '',
          });
          final result = CompressItemResult(
            rootRelPath: row.rootRelPath,
            action: row.action,
            ok: false,
            errorCode: error.code ?? 'compress.itemFailed',
          );
          results.add(result);
          onItem?.call(index, result);
        } on Object catch (error, stack) {
          AppLogger.instance.exception(
            'compress',
            'task.itemCrashed',
            error,
            stack,
            {'taskId': task.id, 'root': row.rootRelPath},
          );
          final result = CompressItemResult(
            rootRelPath: row.rootRelPath,
            action: row.action,
            ok: false,
            errorCode: 'compress.itemFailed',
          );
          results.add(result);
          onItem?.call(index, result);
        }
      }
    } on AppError catch (error) {
      // 取消不是失败：已处理的行已经落盘，下次检测时不会重做。
      if (error.category != AppErrorCategory.cancelled) rethrow;
      return CompressTaskRunResult(items: results, cancelled: true);
    }
    return CompressTaskRunResult(items: results);
  }

  Future<_RowOutcome> _compressRow({
    required Task task,
    required CompressConfig config,
    required CompressRow row,
    required Map<String, FsEntry> entries,
    required CompressTaskSnapshot snapshot,
    required String? password,
    required CancellationToken? cancel,
    required int index,
    required void Function(int index, ArchiveProgress progress, String name)?
    onArchiveProgress,
  }) async {
    final deleted = <String>[];
    // 命名规则变过（后缀/加密范围）的旧包先删掉，避免同名残留与新包并存。
    for (final name in row.staleArchives) {
      if (await _deleteArchive(config, name)) deleted.add(name);
    }

    var working = snapshot;
    for (final name in row.staleArchives) {
      working = working.copyWith(archives: {...working.archives}..remove(name));
    }

    final written = <String>[];
    final producedArchives = <SnapshotArchive>[];
    final archives = {...working.archives};
    final files = {...working.files};

    // 只重打真的变了的那一组：同一根里高频文件变了不代表普通包也要重写。
    // 没变的包既不重新压缩，也照旧留在快照与磁盘上（见下面 produced 的清理）。
    for (final artifact in row.rebuildArtifacts) {
      cancel?.throwIfCancelled();
      if (artifact.encrypted && (password == null || password.isEmpty)) {
        throw AppError(
          AppErrorCategory.auth,
          code: 'compress.password.required',
          message: '加密任务缺少运行时口令',
        );
      }
      final outputPath = _join(config.outputPath, artifact.name);
      await for (final progress in engine.createZip(
        ZipRequest(
          entries: artifact.entries(task.local.path),
          outputPath: outputPath,
          level: config.level,
          password: artifact.encrypted ? password : null,
        ),
        cancel: cancel,
      )) {
        onArchiveProgress?.call(index, progress, artifact.name);
      }
      final file = File(outputPath);
      final stat = await file.stat();
      // 「大小与修改时间」档不读文件内容：压缩包只记大小与 mtime。
      final checksum = policyUsesDigest(task.checksum)
          ? await hashFile(outputPath, task.checksum)
          : '';
      final archive = SnapshotArchive(
        name: artifact.name,
        rootRelPath: artifact.rootRelPath,
        size: stat.size,
        checksum: checksum,
        modified: stat.modified,
        hot: artifact.hot,
        encrypted: artifact.encrypted,
      );
      archives[artifact.name] = archive;
      producedArchives.add(archive);
      written.add(artifact.name);

      // 源文件校验值：文件没动就沿用旧值，避免每次压缩都把整个目录重读一遍。
      // 「大小与修改时间」档根本不记摘要，省掉这次读取。
      final digest = policyUsesDigest(task.checksum);
      for (final entry in artifact.files) {
        final old = snapshot.files[entry.path];
        final reuse =
            digest &&
            old != null &&
            old.size == entry.size &&
            sameModifiedAtSecond(old.modified, entry.modified) &&
            old.checksum.isNotEmpty;
        final fileChecksum = reuse
            ? old.checksum
            : digest
            ? await hashFile(
                _sourcePath(task.local.path, entry.path),
                task.checksum,
              )
            : '';
        files[entry.path] = SnapshotFile(
          size: entry.size,
          modified: entry.modified,
          checksum: fileChecksum,
        );
      }
    }

    // 本根下的文件集合以本次压缩为准：被排除、被删除的文件不再留在快照里。
    final rootPrefix = '${row.rootRelPath}/';
    for (final path in working.files.keys.toList()) {
      if (!path.startsWith(rootPrefix)) continue;
      if (!files.containsKey(path)) files.remove(path);
    }
    // 本根应有但这次没产出的包（配置里取消的加密范围等）一并清掉。
    final produced = {for (final artifact in row.artifacts) artifact.name};
    for (final archive in working.archives.values.toList()) {
      if (archive.rootRelPath != row.rootRelPath) continue;
      if (produced.contains(archive.name)) continue;
      archives.remove(archive.name);
      if (await _deleteArchive(config, archive.name)) deleted.add(archive.name);
    }

    return _RowOutcome(
      snapshot: working.copyWith(
        files: files,
        archives: archives,
        checksumPolicy: task.checksum.name,
      ),
      result: CompressItemResult(
        rootRelPath: row.rootRelPath,
        action: row.action,
        written: written,
        archives: producedArchives,
        deleted: deleted,
      ),
    );
  }

  Future<List<String>> _deleteArchives(
    CompressConfig config,
    CompressRow row,
  ) async {
    final deleted = <String>[];
    for (final archive in row.archives) {
      if (await _deleteArchive(config, archive.name)) deleted.add(archive.name);
    }
    for (final name in row.staleArchives) {
      if (await _deleteArchive(config, name)) deleted.add(name);
    }
    return deleted;
  }

  Future<bool> _deleteArchive(CompressConfig config, String name) async {
    final file = File(_join(config.outputPath, name));
    try {
      if (!await file.exists()) return false;
      await file.delete();
      return true;
    } on FileSystemException catch (error) {
      AppLogger.instance.warn('compress', 'archive.deleteFailed', {
        'path': file.path,
        'message': error.message,
      });
      return false;
    }
  }

  CompressTaskSnapshot _removeRoot(
    CompressTaskSnapshot snapshot,
    String rootRelPath,
  ) {
    final prefix = rootRelPath.isEmpty ? '' : '$rootRelPath/';
    return snapshot.copyWith(
      files: {
        for (final entry in snapshot.files.entries)
          if (prefix.isNotEmpty && !entry.key.startsWith(prefix))
            entry.key: entry.value,
      },
      archives: {
        for (final entry in snapshot.archives.entries)
          if (entry.value.rootRelPath != rootRelPath) entry.key: entry.value,
      },
    );
  }

  String _sourcePath(String localRoot, String relPath) {
    final root = localRoot.replaceAll(RegExp(r'[\\/]+$'), '');
    return '$root/$relPath';
  }

  String _join(String outputPath, String name) {
    final base = outputPath.replaceAll(RegExp(r'[\\/]+$'), '');
    return '$base/$name';
  }
}

class _RowOutcome {
  const _RowOutcome({required this.snapshot, required this.result});

  final CompressTaskSnapshot snapshot;
  final CompressItemResult result;
}
