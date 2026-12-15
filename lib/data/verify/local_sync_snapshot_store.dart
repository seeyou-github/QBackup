import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/app_paths.dart';
import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/models/remote.dart';
import '../../domain/models/remote_config.dart';
import '../../domain/services/remote_service.dart';
import 'sync_snapshot.dart';
import 'sync_snapshot_locator.dart';
import 'sync_snapshot_store.dart';

/// 同步快照的存储接口。
///
/// 运行与预览只依赖它，不关心快照落在本地文件还是旧远端目录；旧实现
/// [SyncSnapshotStore] 只在「第一次升级导入」时被用到。
abstract class SyncSnapshotStorage {
  /// 给人看的位置（日志、CLI 断言用）。
  String describe();

  /// 读取快照；不存在抛 `snapshot.notFound`，损坏抛 `snapshot.corrupt`。
  Future<SyncSnapshot> load();

  /// 三态读取：目标端为空 → 冷启动；目标端有内容但没快照 → `snapshot.missing`。
  Future<SyncSnapshot> loadOrColdStart({
    required bool targetHasPayload,
    required String remotePath,
  });

  /// 整份覆盖写（收尾合并、导入、接管基准）。
  Future<void> save(SyncSnapshot snapshot);

  /// 每成功一个文件立即追加一条记账（journal），不重写整份 JSON。
  Future<void> recordPut({
    required String path,
    required int size,
    DateTime? modified,
    String? md5,
  });

  /// 每成功删除一个文件立即追加一条记账。
  Future<void> recordDelete(String path);

  /// 只刷新时间戳（3.3「内容未变」）时追加一条记账。
  Future<void> recordRefresh({
    required String path,
    DateTime? modified,
    String? md5,
  });

  /// 等待已排队的 journal 追加全部落盘（暂停/取消时收尾用）。
  Future<void> flush();

  /// 是否还留着未合并回 JSON 的 journal（上次崩溃/强杀的遗留）。
  ///
  /// 本轮没有传输、不需要重写快照时，调用方靠它决定要不要顺手整理一次：
  /// 否则 `.journal` 会一直残留，每次加载都重放，快照里的最后同步时间也不更新。
  Future<bool> hasPendingJournal();
}

/// 本地同步快照：`AppData/config/Sync/<目标>.json`。
///
/// - 文件名由 [SyncSnapshotLocator] 按目标目录生成，**不含 taskId**；
/// - 内容格式沿用 v3（`{version, kind, target, generatedAt, files}`），明文 JSON；
/// - 旁挂一个同名 `.journal`：每成功一个文件追加一行，收尾时合并回 JSON 再删掉。
///   这样「异常中断」最多丢最后一条，不会把已经传完的文件重传一遍；
/// - 第一次升级时如果本地没有快照，会**只读**导入旧远端
///   `.qbackup/sync.snapshot.json.gz`，导入成功后按用户要求删除远端旧文件。
class LocalSyncSnapshotStore implements SyncSnapshotStorage {
  LocalSyncSnapshotStore({
    required this.target,
    required this.directory,
    this.legacy,
    this.legacyRemover,
  });

  final SyncSnapshotTarget target;
  final Directory directory;

  /// 旧远端快照：只在本地没有快照时读一次，用于平滑升级。
  final SyncSnapshotStore? legacy;

  /// 旧快照删除能力；后端不支持删除时只记日志，不阻塞同步。
  final RemoteFileRemover? legacyRemover;

  late final SyncSnapshotLocator _locator = SyncSnapshotLocator(directory);
  File? _resolved;

  /// 所有写操作（journal 追加、整份覆盖）串行化：并发上传时也能保证
  /// 「先写文件、后记账」的顺序，避免整份覆盖和追加互相踩。
  Future<void> _queue = Future<void>.value();

  /// 按任务目标创建本地 store。
  static Future<LocalSyncSnapshotStore> forTarget({
    required RemoteConfig config,
    required String targetPath,
    required RemoteService service,
    SnapshotMove? move,
  }) async {
    final dir = await AppPaths.syncSnapshots();
    final local = config.kind == RemoteKind.local;
    // 与仓库里其它地方一致：不依赖 `is` 的类型提升，显式转换。
    final remover = service is RemoteFileRemover
        ? service as RemoteFileRemover
        : null;
    return LocalSyncSnapshotStore(
      target: SyncSnapshotTarget(
        kind: config.kind.name,
        name: local ? '本地' : config.name,
        path: targetPath,
        // 局域网目标用设备指纹做账本身份：同名不同设备、接收端改名都不串账。
        id: config.kind == RemoteKind.lan
            ? (config.lan?.fingerprint.trim() ?? '')
            : '',
      ),
      directory: dir,
      // 快照已落在发送端本地；LAN 是新增后端，不存在旧远端快照，不发起
      // 远端 `.qbackup/sync.snapshot.json.gz` 导入请求（否则首次同步会得到
      // `lan.path.notFound` 而进不了正常流程）。
      legacy: config.kind == RemoteKind.lan
          ? null
          : SyncSnapshotStore(
              service: service,
              remote: config,
              remoteRoot: targetPath,
              move: move,
            ),
      legacyRemover: remover,
    );
  }

  /// 本地快照的完整路径（尚未解决撞名时按规则名给出）。
  @override
  String describe() => p.join(directory.path, _locator.fileNameFor(target));

  /// 当前快照文件；撞名（同名但 target 不同）时自动带哈希后缀。
  Future<File> resolveFile() async {
    final cached = _resolved;
    if (cached != null) return cached;
    final primary = _locator.fileFor(target);
    if (!await primary.exists()) return _resolved = primary;
    final existing = await _readTarget(primary);
    if (existing == null || existing.matches(target)) {
      return _resolved = primary;
    }
    return _resolved = _locator.collisionFileFor(target);
  }

  File journalFile(File snapshotFile) => File('${snapshotFile.path}.journal');

  @override
  Future<SyncSnapshot> load() async {
    final file = await resolveFile();
    final journal = journalFile(file);
    if (await file.exists()) {
      final snapshot = _decode(await file.readAsBytes(), file.path);
      return _replayJournal(journal, snapshot);
    }
    // 首次运行就崩溃：JSON 还没写，但 journal 已经记了传成功的文件。
    // 这时不能当「没有快照」，否则会把它们全部重传。
    if (await journal.exists()) {
      return _replayJournal(
        journal,
        SyncSnapshot(
          generatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          target: target,
        ),
      );
    }
    final imported = await _importLegacy();
    if (imported == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'snapshot.notFound',
        message: file.path,
      );
    }
    return imported;
  }

  @override
  Future<SyncSnapshot> loadOrColdStart({
    required bool targetHasPayload,
    required String remotePath,
  }) async {
    try {
      return await load();
    } on AppError catch (error) {
      if (error.code != 'snapshot.notFound') rethrow;
      if (!targetHasPayload) {
        return SyncSnapshot(
          generatedAt: DateTime.now().toUtc(),
          target: target,
        );
      }
      throw AppError(
        AppErrorCategory.config,
        code: 'snapshot.missing',
        message: remotePath,
      );
    }
  }

  @override
  Future<void> save(SyncSnapshot snapshot) => _enqueue(() async {
    final value = snapshot.target == null
        ? snapshot.copyWith(target: target)
        : snapshot;
    final file = await resolveFile();
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(utf8.encode(value.encodeJson()), flush: true);
    await tmp.rename(file.path);
    // 整份 JSON 已经包含 journal 里的全部改动：便签可以扔了。
    await _deleteQuietly(journalFile(file));
  });

  @override
  Future<void> recordPut({
    required String path,
    required int size,
    DateTime? modified,
    String? md5,
  }) => _append({
    't': 'put',
    'path': path,
    'size': size,
    if (modified != null) 'mtime': modified.toUtc().toIso8601String(),
    if (md5 != null && md5.isNotEmpty) 'md5': md5,
  });

  @override
  Future<void> recordDelete(String path) => _append({'t': 'del', 'path': path});

  @override
  Future<void> recordRefresh({
    required String path,
    DateTime? modified,
    String? md5,
  }) => _append({
    't': 'touch',
    'path': path,
    if (modified != null) 'mtime': modified.toUtc().toIso8601String(),
    if (md5 != null && md5.isNotEmpty) 'md5': md5,
  });

  @override
  Future<void> flush() => _enqueue(() async {});

  @override
  Future<bool> hasPendingJournal() async {
    final file = await resolveFile();
    return journalFile(file).exists();
  }

  Future<void> _append(Map<String, Object?> record) => _enqueue(() async {
    try {
      final file = await resolveFile();
      await file.parent.create(recursive: true);
      final line =
          '${jsonEncode({...record, 'ts': DateTime.now().toUtc().toIso8601String()})}\n';
      await journalFile(file)
          .writeAsString(line, mode: FileMode.append, flush: true);
    } on Object catch (error, stack) {
      // 记账失败不能把传输判失败：收尾还会整份写一次，最多丢这一次增量。
      AppLogger.instance.exception(
        'run',
        'snapshot.journalFailed',
        error,
        stack,
        {'path': describe()},
      );
    }
  });

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  /// 第一次升级：本地没有快照时，只读导入旧远端快照，随后删除远端旧文件。
  Future<SyncSnapshot?> _importLegacy() async {
    final store = legacy;
    if (store == null) return null;
    try {
      final remote = await store.load();
      final imported = SyncSnapshot(
        generatedAt: remote.generatedAt,
        files: remote.files,
        target: target,
      );
      await save(imported);
      await _removeLegacy(store);
      AppLogger.instance.info('run', 'snapshot.migrated', {
        'from': store.pathFor(),
        'to': describe(),
        'files': imported.length,
      });
      return imported;
    } on AppError catch (error) {
      if (error.code == 'snapshot.notFound') return null;
      rethrow;
    }
  }

  Future<void> _removeLegacy(SyncSnapshotStore store) async {
    final remover = legacyRemover;
    if (remover == null) return;
    try {
      await remover.delete(store.remote, store.pathFor());
    } on Object catch (error, stack) {
      // 删不掉只影响「旧文件残留」，不该阻塞同步；下次也不会再导入
      // （本地已经有快照了）。
      AppLogger.instance.exception(
        'run',
        'snapshot.legacyRemoveFailed',
        error,
        stack,
        {'path': store.pathFor()},
      );
    }
  }

  SyncSnapshot _decode(List<int> bytes, String path) {
    final SyncSnapshot snapshot;
    try {
      snapshot = SyncSnapshot.decodeJson(bytes);
    } on FormatException catch (error) {
      throw AppError(
        AppErrorCategory.config,
        code: 'snapshot.corrupt',
        message: '${error.message} @ $path',
      );
    }
    final header = snapshot.target;
    if (header != null && !header.matches(target)) {
      // 同名但不是同一个目标：绝不能拿别人的账本当自己的基准。
      throw AppError(
        AppErrorCategory.config,
        code: 'snapshot.corrupt',
        message: 'target mismatch @ $path',
      );
    }
    return snapshot;
  }

  /// 回放 journal：只追加/删除/刷新，不需要整份重写。
  Future<SyncSnapshot> _replayJournal(File journal, SyncSnapshot base) async {
    if (!await journal.exists()) return base;
    List<String> lines;
    try {
      lines = await journal.readAsLines();
    } on FileSystemException {
      return base;
    }
    final files = <String, SyncEntry>{...base.files};
    var generatedAt = base.generatedAt;
    for (final line in lines) {
      final text = line.trim();
      if (text.isEmpty) continue;
      try {
        final record = jsonDecode(text);
        if (record is! Map) continue;
        final type = record['t'];
        final path = record['path'] as String?;
        if (path == null || path.isEmpty) continue;
        switch (type) {
          case 'put':
            files[path] = SyncEntry(
              size: (record['size'] as num?)?.toInt() ?? 0,
              mtime: record['mtime'] as String?,
              md5: record['md5'] as String?,
            );
          case 'del':
            files.remove(path);
          case 'touch':
            final old = files[path];
            if (old == null) continue;
            files[path] = SyncEntry(
              size: old.size,
              mtime: record['mtime'] as String? ?? old.mtime,
              md5: (record['md5'] as String?) ?? old.md5,
              adopted: old.adopted,
            );
        }
        final stamp = record['ts'];
        if (stamp is String) {
          final parsed = DateTime.tryParse(stamp);
          if (parsed != null && parsed.isAfter(generatedAt)) {
            generatedAt = parsed;
          }
        }
      } on Object {
        // 崩溃时最后一行可能写了一半：跳过它，前面的照样生效。
        continue;
      }
    }
    return base.copyWith(files: files, generatedAt: generatedAt);
  }

  /// 读文件里的 `target`（只用于撞名判定；解析失败返回 null）。
  Future<SyncSnapshotTarget?> _readTarget(File file) async {
    try {
      final bytes = await file.readAsBytes();
      return SyncSnapshot.decodeJson(bytes).target;
    } on Object {
      return null;
    }
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // 删不掉不影响下次加载：回放是幂等的。
    }
  }
}
