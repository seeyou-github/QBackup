import 'dart:convert';
import 'dart:io';

import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../models/archive.dart';
import '../models/compress_config.dart';
import '../models/fs_entry.dart';
import '../models/remote.dart';
import '../models/run_record.dart';
import '../models/task.dart';
import '../planning/compress_planner.dart';
import '../scanning/local_scanner.dart';
import '../services/remote_service.dart';
import 'cancellation.dart';
import '../../data/archive/archive_engine.dart';
import '../../data/verify/hash.dart';
import '../../data/webdav/transfer_engine.dart';

/// 上次运行的压缩产物清单，用于「仅脏根重建」与旧产物清理。
abstract class CompressSnapshotStore {
  Future<CompressSnapshot?> load(String taskId);

  Future<void> save(String taskId, CompressSnapshot snapshot);
}

/// 内存实现：用于测试与不落盘的临时运行。
class MemoryCompressSnapshotStore implements CompressSnapshotStore {
  final Map<String, CompressSnapshot> _byTask = {};

  @override
  Future<CompressSnapshot?> load(String taskId) async => _byTask[taskId];

  @override
  Future<void> save(String taskId, CompressSnapshot snapshot) async {
    _byTask[taskId] = snapshot;
  }
}

/// 单文件 JSON 实现：每个任务一个 `<taskId>.json`。
class FileCompressSnapshotStore implements CompressSnapshotStore {
  FileCompressSnapshotStore(this.directory);

  final String directory;

  File _fileFor(String taskId) =>
      File('$directory${Platform.pathSeparator}$taskId.json');

  @override
  Future<CompressSnapshot?> load(String taskId) async {
    final file = _fileFor(taskId);
    if (!await file.exists()) return null;
    try {
      final json = jsonDecode(await file.readAsString());
      if (json is! Map) return null;
      final artifacts = <String, ArtifactState>{};
      final rawArtifacts = json['artifacts'];
      if (rawArtifacts is Map) {
        for (final entry in rawArtifacts.entries) {
          final name = entry.key.toString();
          final value = entry.value;
          if (value is! Map) continue;
          artifacts[name] = ArtifactState(
            name: name,
            sha256: value['sha256'] as String?,
            size: (value['size'] as num?)?.toInt() ?? 0,
            files: _decodeFiles(value['files']),
          );
        }
      }
      return CompressSnapshot(
        artifacts: artifacts,
        failed:
            (json['failed'] as List?)?.whereType<String>().toSet() ??
            const <String>{},
        copies: _decodeCopies(json['copies']),
      );
    } on FormatException {
      // 清单损坏按「无历史」处理：全部重建，不做静默跳过。
      return null;
    }
  }

  @override
  Future<void> save(String taskId, CompressSnapshot snapshot) async {
    final file = _fileFor(taskId);
    await file.parent.create(recursive: true);
    final payload = {
      'schemaVersion': 1,
      'artifacts': {
        for (final entry in snapshot.artifacts.entries)
          entry.key: {
            'sha256': entry.value.sha256,
            'size': entry.value.size,
            'files': {
              for (final file in entry.value.files.values)
                file.path: {
                  'size': file.size,
                  'modified': file.modified?.toIso8601String(),
                },
            },
          },
      },
      'failed': snapshot.failed.toList(),
      'copies': {
        for (final entry in snapshot.copies.entries)
          entry.key: {
            'size': entry.value.size,
            'modified': entry.value.modified?.toIso8601String(),
          },
      },
    };
    await file.writeAsString(jsonEncode(payload));
  }

  /// 老清单没有 `copies` 段：读出来当空，散文件下一轮按「首次复制」处理。
  static Map<String, FsEntry> _decodeCopies(Object? value) {
    if (value is! Map) return const {};
    final result = <String, FsEntry>{};
    for (final entry in value.entries) {
      final path = entry.key.toString();
      final data = entry.value;
      if (data is! Map) continue;
      final modified = data['modified'];
      result[path] = FsEntry(
        path: path,
        isDirectory: false,
        size: (data['size'] as num?)?.toInt() ?? 0,
        modified: modified is String ? DateTime.tryParse(modified) : null,
      );
    }
    return result;
  }

  static Map<String, FsEntry> _decodeFiles(Object? value) {
    if (value is! Map) return const {};
    final result = <String, FsEntry>{};
    for (final entry in value.entries) {
      final path = entry.key.toString();
      final data = entry.value;
      if (data is! Map) continue;
      final modified = data['modified'];
      result[path] = FsEntry(
        path: path,
        isDirectory: false,
        size: (data['size'] as num?)?.toInt() ?? 0,
        modified: modified is String ? DateTime.tryParse(modified) : null,
      );
    }
    return result;
  }
}

/// 汇总「产物是否已存在」：远端目录列表 + 本地残留 zip。
///
/// 差异预览与运行必须用同一套判定，否则会出现「预览说跳过、执行又重建」。
Future<Map<String, ArtifactPresence>> resolveArtifactPresence({
  required RemoteService service,
  required RemoteConfig remote,
  required String remotePath,
  required CompressConfig config,
  CompressSnapshot? previous,
}) async {
  final presence = <String, ArtifactPresence>{};
  for (final name in await listRemoteArtifacts(service, remote, remotePath)) {
    presence[name] = const ArtifactPresence(exists: true);
  }
  // 本地仍有产物时也算存在：远端删除过、本地可复用，不必重建。
  for (final name in previous?.artifacts.keys ?? const <String>[]) {
    if (presence.containsKey(name)) continue;
    final localZip = File(_artifactPath(config, name));
    if (await localZip.exists()) {
      presence[name] = const ArtifactPresence(exists: true);
    }
  }
  return presence;
}

/// 远端目录下已有的文件名集合；目录不存在视为空，网络错误继续上抛。
Future<Set<String>> listRemoteArtifacts(
  RemoteService service,
  RemoteConfig remote,
  String remotePath,
) async {
  try {
    final entries = await service.list(remote, remotePath);
    return {
      for (final entry in entries)
        if (!entry.isDirectory) entry.name,
    };
  } on AppError catch (error) {
    if (error.category == AppErrorCategory.network) rethrow;
    return const {};
  }
}

String _artifactPath(CompressConfig config, String name) {
  final base = config.outputPath.replaceAll(RegExp(r'[\\/]+$'), '');
  return '$base/$name';
}

/// 一次压缩运行的汇总。
class CompressRunResult {
  const CompressRunResult({
    required this.plan,
    this.uploaded = const [],
    this.deleted = const [],
    this.failed = const [],
    this.copied = const [],
    this.uploadedBytes = 0,
    this.copiedBytes = 0,
    this.skipped = 0,
  });

  final CompressPlan plan;

  /// 本次成功上传的产物名。
  final List<String> uploaded;

  /// 同步模式下删除的旧产物名。
  final List<String> deleted;

  /// 失败的产物名。
  final List<String> failed;

  /// 本次成功复制到保存目录的根目录散文件名。
  final List<String> copied;

  final int uploadedBytes;

  final int copiedBytes;

  /// 因内容未变而跳过的产物数。
  final int skipped;

  bool get hasFailures => failed.isNotEmpty;

  bool get hasWork =>
      uploaded.isNotEmpty || deleted.isNotEmpty || copied.isNotEmpty;
}

/// 压缩计划摘要：进度页需要分母，运行期一次性抛给上层。
class CompressPlanSummary {
  const CompressPlanSummary({
    required this.artifacts,
    required this.files,
    required this.inputBytes,
    this.skipped = 0,
    this.stale = 0,
  });

  /// 待构建的产物数（zip 个数）。
  final int artifacts;

  /// 待压缩的文件数。
  final int files;

  /// 待压缩的源文件总字节数（压缩阶段分母）。
  final int inputBytes;

  /// 内容未变、直接跳过的产物数。
  final int skipped;

  /// 待清理的旧产物数。
  final int stale;

  bool get hasWork => artifacts > 0 || stale > 0;
}

/// 已构建待上传的产物。
class _BuiltArtifact {
  const _BuiltArtifact({required this.plan, required this.bytes});

  final CompressArtifactPlan plan;
  final int bytes;
}

/// 压缩模式运行编排（设计文档 §6.3）。
///
/// 阶段 1 在本地构建 zip（ArchiveEngine），阶段 2 只上传选中根的产物：
/// 复制模式零 DELETE；同步模式按清单删除「上次产出、本次不再产出」的旧 zip，
/// 并受 maxDelete 保护。未选中的根不产生任何压缩与传输。
class CompressRunService {
  CompressRunService({
    required this.engine,
    required this.store,
    required this.scanner,
    required this.planner,
    this.retry,
  });

  final ArchiveEngine engine;
  final CompressSnapshotStore store;
  final LocalScanner scanner;
  final CompressPlanner planner;

  /// 单个产物上传失败时的重试策略；为空表示不重试。
  final Future<T> Function<T>(Future<T> Function() action)? retry;

  Future<CompressRunResult> run({
    required Task task,
    required CompressConfig config,
    required RemoteService service,
    required RemoteConfig remote,
    required String remotePath,
    String? password,
    RemoteDelete? delete,
    CancellationToken? cancel,
    void Function(ArchiveProgress progress, String artifactName)? onProgress,
    void Function(String artifactName, bool ok)? onArtifact,
    void Function(RunPhase phase)? onPhase,
    void Function(CompressPlanSummary summary)? onPlan,
    void Function(String artifactName, int files, int bytes, String outputPath)?
    onArtifactStart,
    void Function(String artifactName, int bytes)? onArtifactUploaded,
    void Function(String artifactName)? onArtifactDeleted,
  }) async {
    if (task.local.kind != LocalRootKind.path) {
      throw AppError(
        AppErrorCategory.config,
        code: 'run.localUnsupported',
        message: '压缩模式要求本地路径根（SAF 仅支持直连模式）',
      );
    }
    final errors = config.validate();
    if (errors.isNotEmpty) {
      throw AppError(
        AppErrorCategory.config,
        code: 'compress.invalid',
        message: errors.join(', '),
      );
    }
    if (config.hasEncryption && (password == null || password.isEmpty)) {
      throw AppError(
        AppErrorCategory.auth,
        code: 'compress.password.required',
        message: '加密任务缺少运行时口令',
      );
    }

    onPhase?.call(RunPhase.scan);
    final previous = await store.load(task.id);
    final scanned = await scanner.scan(
      task.local.path,
      isCancelled: cancel == null ? null : () => cancel.isCancelled,
    );

    onPhase?.call(RunPhase.plan);
    // 远端已有产物 + 本地残留 zip：用于判定「产物缺失」。
    final presence = await resolveArtifactPresence(
      service: service,
      remote: remote,
      remotePath: remotePath,
      config: config,
      previous: previous,
    );

    final plan = planner.plan(
      config: config,
      local: scanned.entries,
      localRootPath: task.local.path,
      previous: previous,
      presence: presence,
    );
    onPlan?.call(
      CompressPlanSummary(
        artifacts: plan.artifacts.length,
        files: plan.totalFiles,
        inputBytes: plan.totalInputBytes,
        skipped: plan.upToDate.length,
        stale: plan.staleArtifacts.length,
      ),
    );

    // 阶段 1：本地构建全部 zip。先全部建好再统一上传，
    // 压缩与传输才能各自拥有独立的进度区间（35% / 65%）。
    final failed = <String>[];
    final built = <_BuiltArtifact>[];
    if (plan.artifacts.isNotEmpty) onPhase?.call(RunPhase.compress);
    for (final artifact in plan.artifacts) {
      cancel?.throwIfCancelled();
      onArtifactStart?.call(
        artifact.artifactName,
        artifact.entries.length,
        artifact.totalBytes,
        artifact.outputPath,
      );
      try {
        // 只依赖冻结的 ArchiveEngine 接口：消费进度流即可，
        // 产物大小与哈希在落盘后自行读取。
        await for (final progress in engine.createZip(
          ZipRequest(
            entries: artifact.entries,
            outputPath: artifact.outputPath,
            level: config.level,
            password: artifact.encrypted ? password : null,
          ),
          cancel: cancel,
        )) {
          onProgress?.call(progress, artifact.artifactName);
        }
        built.add(
          _BuiltArtifact(
            plan: artifact,
            bytes: await File(artifact.outputPath).length(),
          ),
        );
      } on AppError catch (error) {
        if (error.category == AppErrorCategory.cancelled) rethrow;
        // 以前这里什么都不记，出问题只能靠猜。带上 code/message/path，
        // 至少日志里能看出是哪个文件挡住了压缩。
        AppLogger.instance.warn('run', 'compress.artifactFailed', {
          'taskId': task.id,
          'artifact': artifact.artifactName,
          'code': error.code ?? '',
          'message': error.message ?? '',
          'path': error.path ?? '',
        });
        failed.add(artifact.artifactName);
        onArtifact?.call(artifact.artifactName, false);
      } catch (error) {
        AppLogger.instance.warn('run', 'compress.artifactCrashed', {
          'taskId': task.id,
          'artifact': artifact.artifactName,
          'error': '$error',
        });
        failed.add(artifact.artifactName);
        onArtifact?.call(artifact.artifactName, false);
      }
    }

    // 阶段 2：逐个上传已构建的产物。
    final uploaded = <String>[];
    var uploadedBytes = 0;
    if (built.isNotEmpty) onPhase?.call(RunPhase.transfer);
    for (final item in built) {
      cancel?.throwIfCancelled();
      final name = item.plan.artifactName;
      try {
        await _ensureRemoteDir(service, remote, remotePath);
        final target = _remoteJoin(remotePath, name);
        final handle = await service.upload(
          remote,
          item.plan.outputPath,
          target,
        );
        await handle.done;
        uploaded.add(name);
        uploadedBytes += item.bytes;
        onArtifactUploaded?.call(name, item.bytes);
        onArtifact?.call(name, true);
      } on AppError catch (error) {
        if (error.category == AppErrorCategory.cancelled) rethrow;
        failed.add(name);
        onArtifact?.call(name, false);
      } catch (_) {
        failed.add(name);
        onArtifact?.call(name, false);
      }
    }

    // 阶段 3：根目录散文件不压缩，直接复制到保存目录（与详情页同一语义）。
    final copied = <String>[];
    var copiedBytes = 0;
    for (final copy in plan.copies) {
      cancel?.throwIfCancelled();
      try {
        final target = File(copy.targetPath);
        await target.parent.create(recursive: true);
        await File(copy.srcPath).copy(copy.targetPath);
        copied.add(copy.name);
        copiedBytes += copy.size;
      } catch (_) {
        // 单个散文件复制失败不阻塞压缩包：下一轮会重试。
      }
    }
    for (final name in plan.staleCopies) {
      cancel?.throwIfCancelled();
      try {
        final target = File(_artifactPath(config, name));
        if (await target.exists()) await target.delete();
      } catch (_) {
        // 删不掉就留着，下一轮再试。
      }
    }

    // 同步模式清理旧产物；复制模式保留。
    final deleted = <String>[];
    if (task.direction.deletesExtras && plan.staleArtifacts.isNotEmpty) {
      if (task.deleteGuardEnabled &&
          plan.staleArtifacts.length > task.maxDelete) {
        throw AppError(
          AppErrorCategory.guard,
          code: 'run.maxDelete',
          message:
              '${plan.staleArtifacts.length} deletes exceed max ${task.maxDelete}',
        );
      }
      for (final name in plan.staleArtifacts) {
        cancel?.throwIfCancelled();
        try {
          final remove = delete;
          if (remove == null) break;
          await remove(remote, _remoteJoin(remotePath, name));
          deleted.add(name);
          onArtifactDeleted?.call(name);
        } catch (_) {
          // 删除失败不阻塞其它产物；下次运行仍会重试。
        }
      }
    }

    await _persist(
      taskId: task.id,
      plan: plan,
      failed: failed,
      previous: previous,
    );

    return CompressRunResult(
      plan: plan,
      uploaded: uploaded,
      deleted: deleted,
      failed: failed,
      copied: copied,
      uploadedBytes: uploadedBytes,
      copiedBytes: copiedBytes,
      skipped: plan.upToDate.length,
    );
  }

  /// 保存本次清单：成功产物记录哈希与文件快照，失败产物进入 failed 集合。
  Future<void> _persist({
    required String taskId,
    required CompressPlan plan,
    required List<String> failed,
    CompressSnapshot? previous,
  }) async {
    final artifacts = <String, ArtifactState>{};
    for (final artifact in [...plan.artifacts, ...plan.upToDate]) {
      if (failed.contains(artifact.artifactName)) continue;
      final file = File(artifact.outputPath);
      artifacts[artifact.artifactName] = ArtifactState(
        name: artifact.artifactName,
        sha256: await _hashIfExists(file),
        size: await _sizeIfExists(file),
        files: {
          // 目录条目不是「文件」：记进清单的话，下一轮会把它当成一个已被删除
          // 的文件，把空文件夹的包判成「有变动」而反复重建。
          for (final entry in artifact.entries)
            if (!entry.isDirectory)
              entry.entryName: FsEntry(
                path: entry.entryName,
                isDirectory: false,
                size: entry.size,
                modified: entry.modifiedAt,
              ),
        },
      );
    }
    // 散文件副本的记录：本次复制成功的写进去，本次没动过的原样保留，
    // 源文件已删的（staleCopies）从记录里去掉。
    final touched = <String>{
      for (final copy in plan.copies) copy.name,
      ...plan.staleCopies,
    };
    final copies = <String, FsEntry>{
      for (final entry
          in previous?.copies.entries ?? const <String, FsEntry>{}.entries)
        if (!touched.contains(entry.key)) entry.key: entry.value,
    };
    for (final copy in plan.copies) {
      if (!await File(copy.targetPath).exists()) continue;
      copies[copy.name] = FsEntry(
        path: copy.name,
        isDirectory: false,
        size: copy.size,
        modified: copy.modified,
      );
    }

    await store.save(
      taskId,
      CompressSnapshot(
        artifacts: artifacts,
        failed: failed.toSet(),
        copies: copies,
      ),
    );
  }

  Future<void> _ensureRemoteDir(
    RemoteService service,
    RemoteConfig remote,
    String remotePath,
  ) async {
    final normalized = remotePath.replaceAll(RegExp(r'^/+|/+$'), '');
    if (normalized.isEmpty) return;
    try {
      await service.mkdir(remote, normalized);
    } on AppError catch (error) {
      // 405/已存在不算错误；其它情况交给上传去暴露。
      if (error.category == AppErrorCategory.permission) rethrow;
    }
  }

  static String _remoteJoin(String root, String name) {
    final base = root.replaceAll(RegExp(r'/+$'), '');
    return base.isEmpty ? name : '$base/$name';
  }

  static Future<String?> _hashIfExists(File file) async =>
      await file.exists() ? hashFile(file.path, ChecksumPolicy.sha256) : null;

  static Future<int> _sizeIfExists(File file) async =>
      await file.exists() ? await file.length() : 0;
}
