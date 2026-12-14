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
    this.errorPath,
    this.errorMessage,
  });

  final String rootRelPath;
  final CompressRowAction action;

  /// 本次生成的压缩包名。
  final List<String> written;

  /// 本次生成的压缩包（含大小/加密标记）。
  ///
  /// 详情页靠它在一行压完的瞬间就把「输出」列换成新包，不用等收尾的
  /// 全量重检。散文件行（不压缩直接复制）这里是同步过去的副本。
  final List<SnapshotArchive> archives;

  /// 本次删掉的压缩包名。
  final List<String> deleted;

  final bool ok;
  final String? errorCode;

  /// 失败时具体是哪个文件出的问题（被独占占用、没权限……）。
  ///
  /// 为空表示定位不到单个文件（缺口令、整行级别的错误）。
  final String? errorPath;

  /// 失败原因，取自 OS 或底层异常，直接给人看。
  final String? errorMessage;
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
/// 每压好一组包、复制完一个散文件、删掉一批包就立刻把快照落盘——中途断电、
/// 取消、某个文件夹压失败时，已经处理成功的行不会在下次被误判成「需要重做」。
///
/// 单个一级子文件夹 / 散文件出错（文件被占用、IO 错误等）只标记这一行失败，
/// 把错误信息带进 [CompressItemResult]，然后继续处理下一个，不中断整轮执行。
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
              await store.save(task.id, current, root: row.rootRelPath);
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
                // 每压好一组包就落盘：同一行里后面的组失败时，已经压成的
                // 那部分连同文件基准都已经写进库，下次比对只补没压成的那组。
                // 只写这一行涉及的文件夹：整份重写会让 11 万条的快照每行写一次，
                // 一次执行就是几百 MB 的磁盘写入。
                persist: (next) async {
                  await store.save(task.id, next, root: row.rootRelPath);
                  // 内存里也跟上：后面几行以最新快照为基准，这一行已落盘的
                  // 部分不会被后续写入带丢。
                  current = next;
                },
              );
              current = outcome.snapshot;
              results.add(outcome.result);
              onItem?.call(index, outcome.result);
            case CompressRowAction.copyFile:
              // 根目录下的散文件：不压缩，原样复制（覆盖）到保存文件夹。
              final outcome = await _copyRow(
                task: task,
                config: config,
                row: row,
                snapshot: current,
                cancel: cancel,
              );
              current = outcome.snapshot;
              await store.save(task.id, current, root: row.rootRelPath);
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
            'path': error.path ?? '',
          });
          final result = CompressItemResult(
            rootRelPath: row.rootRelPath,
            action: row.action,
            ok: false,
            errorCode: error.code ?? 'compress.itemFailed',
            errorPath: error.path,
            errorMessage: error.message,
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
            errorMessage: '$error',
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
    required Future<void> Function(CompressTaskSnapshot snapshot) persist,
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

    // 有没有还没落盘的改动：每成功落盘一次清掉，收尾只在还有改动时再写一次。
    var dirty = true;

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

      // 这一组已经完整成功：立刻落盘。同一行里后面的组若因文件被占用等原因
      // 失败，这一组压好的包与文件基准不会白做，下次比对只补没压成的那组。
      working = working.copyWith(
        files: files,
        archives: archives,
        checksumPolicy: task.checksum.name,
      );
      await persist(working);
      dirty = false;
    }

    // 本根下的文件集合以本次计划为准：被排除、被删除的文件不再留在快照里，
    // 否则下次比对会一直把它们算成「删除」，这个根每轮都被判成待压缩。
    final rootPrefix = '${row.rootRelPath}/';
    final plannedPaths = <String>{
      for (final artifact in row.artifacts)
        for (final file in artifact.files) file.path,
    };
    final trimmed = [
      for (final path in files.keys)
        if (path.startsWith(rootPrefix) && !plannedPaths.contains(path)) path,
    ];
    for (final path in trimmed) {
      files.remove(path);
      dirty = true;
    }
    // 本根应有但这次没产出的包（配置里取消的加密范围等）一并清掉。
    final produced = {for (final artifact in row.artifacts) artifact.name};
    for (final archive in working.archives.values.toList()) {
      if (archive.rootRelPath != row.rootRelPath) continue;
      if (produced.contains(archive.name)) continue;
      archives.remove(archive.name);
      dirty = true;
      if (await _deleteArchive(config, archive.name)) deleted.add(archive.name);
    }

    final saved = working.copyWith(
      files: files,
      archives: archives,
      checksumPolicy: task.checksum.name,
    );
    if (dirty) await persist(saved);

    return _RowOutcome(
      snapshot: saved,
      result: CompressItemResult(
        rootRelPath: row.rootRelPath,
        action: row.action,
        written: written,
        archives: producedArchives,
        deleted: deleted,
      ),
    );
  }

  /// 散文件：不压缩，直接复制到保存文件夹（同名覆盖）。
  ///
  /// 源目录里的非文件夹条目（`D:/A/a.txt`）不参与压缩，执行时同步成
  /// `D:/B/a.txt`。复制完把源文件的记录写进 `files`、副本的记录写进
  /// `copies`，下次比对才能同时回答「源文件动了没」和「副本还在不在」。
  Future<_RowOutcome> _copyRow({
    required Task task,
    required CompressConfig config,
    required CompressRow row,
    required CompressTaskSnapshot snapshot,
    required CancellationToken? cancel,
  }) async {
    cancel?.throwIfCancelled();
    final name = row.rootRelPath;
    final sourcePath = _sourcePath(task.local.path, name);
    final source = File(sourcePath);
    final target = File(_join(config.outputPath, name));

    final sourceStat = await _statOrThrow(source, sourcePath);
    try {
      await target.parent.create(recursive: true);
      // File.copy 覆盖同名文件：这就是「有变化就同步过去，不问新旧」的语义。
      await source.copy(target.path);
    } on FileSystemException catch (error) {
      throw AppError(
        AppErrorCategory.disk,
        code: 'compress.copyFailed',
        message: error.osError?.message ?? error.message,
        path: sourcePath,
      );
    }
    final targetStat = await _statOrThrow(target, target.path);

    // 源文件摘要：没动过就沿用旧值，别为了复制一遍再读一次大文件。
    final digest = policyUsesDigest(task.checksum);
    final old = snapshot.files[name];
    final reuse =
        digest &&
        old != null &&
        old.size == sourceStat.size &&
        sameModifiedAtSecond(old.modified, sourceStat.modified) &&
        old.checksum.isNotEmpty;
    // 副本与源文件字节相同，摘要直接复用，不再读一遍目标文件。
    final checksum = !digest
        ? ''
        : reuse
        ? old.checksum
        : await hashFile(sourcePath, task.checksum);

    final files = {
      ...snapshot.files,
      name: SnapshotFile(
        size: sourceStat.size,
        modified: sourceStat.modified,
        checksum: checksum,
      ),
    };
    final copies = {
      ...snapshot.copies,
      name: SnapshotFile(
        size: targetStat.size,
        modified: targetStat.modified,
        checksum: checksum,
      ),
    };

    return _RowOutcome(
      snapshot: snapshot.copyWith(
        files: files,
        copies: copies,
        checksumPolicy: task.checksum.name,
      ),
      result: CompressItemResult(
        rootRelPath: name,
        action: row.action,
        written: [name],
        // 这里放的是「保存文件夹里的副本」，界面据此在同一列显示它的大小。
        // 它不会写进 snapshot.archives：那一份只记压缩包。
        archives: [
          SnapshotArchive(
            name: name,
            rootRelPath: name,
            size: targetStat.size,
            checksum: checksum,
            modified: targetStat.modified,
          ),
        ],
      ),
    );
  }

  Future<FileStat> _statOrThrow(File file, String path) async {
    try {
      return await file.stat();
    } on FileSystemException catch (error) {
      throw AppError(
        AppErrorCategory.disk,
        code: 'compress.copyFailed',
        message: error.osError?.message ?? error.message,
        path: path,
      );
    }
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
          if (entry.key != rootRelPath &&
              (prefix.isEmpty || !entry.key.startsWith(prefix)))
            entry.key: entry.value,
      },
      archives: {
        for (final entry in snapshot.archives.entries)
          if (entry.value.rootRelPath != rootRelPath) entry.key: entry.value,
      },
      // 散文件行：源文件被删时，副本基准一起清掉（记录还在的话下次又会被判成
      // 「副本被删」重新复制一遍）。
      copies: {
        for (final entry in snapshot.copies.entries)
          if (entry.key != rootRelPath) entry.key: entry.value,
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
