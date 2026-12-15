import 'dart:io';

import '../../core/app_paths.dart';
import '../../core/errors/app_error.dart';
import '../../domain/models/remote.dart';
import '../../domain/rules/path_utils.dart';
import '../../domain/services/remote_service.dart';
import 'sync_snapshot.dart';

typedef SnapshotMove = Future<void> Function(
  RemoteConfig cfg,
  String from,
  String to,
);

/// 同步快照读写。
///
/// 路径恒为 `<远端同步目录>/.qbackup/sync.snapshot.json.gz`——**按远端目录锚定**，
/// 不含任务 id、设备 id 或本地绝对路径。这是「换设备/换路径不重传」的前提：
/// 快照必须能在新任务里被找到。
///
/// 写入沿用原子替换：本地临时文件 → PUT `.tmp` → MOVE 覆盖。
class SyncSnapshotStore {
  SyncSnapshotStore({
    required this.service,
    required this.remote,
    required this.remoteRoot,
    this.move,
  });

  final RemoteService service;
  final RemoteConfig remote;
  final String remoteRoot;
  final SnapshotMove? move;

  String pathFor() => PathUtils.join(remoteRoot, SyncSnapshot.relativePath);

  /// 读取快照。
  ///
  /// 不存在抛 `snapshot.notFound`，内容损坏抛 `snapshot.corrupt`。**不返回
  /// null**：调用方必须自己决定「没有快照」时算冷启动还是直接报错（见
  /// DirectRunService 的三态判定），悄悄当成空快照会把远端文件全判成多余。
  Future<SyncSnapshot> load() async {
    final target = pathFor();
    final dir = await AppPaths.createTemp('qbackup_snapshot');
    try {
      final file = File(
        '${dir.path}${Platform.pathSeparator}${SyncSnapshot.fileName}',
      );
      try {
        await (await service.download(remote, target, file.path)).done;
      } on AppError catch (error) {
        // 各后端「不存在」都归一成 snapshot.notFound：调用方据此走三态/冷启动，
        // 而不是把 lan.path.notFound 之类的传输错误直接抛给界面。
        if (error.code == 'webdav.notFound' ||
            error.code == 'local.notFound' ||
            error.code == 'lan.path.notFound') {
          throw AppError(
            AppErrorCategory.config,
            code: 'snapshot.notFound',
            message: target,
          );
        }
        rethrow;
      } on PathNotFoundException {
        throw AppError(
          AppErrorCategory.config,
          code: 'snapshot.notFound',
          message: target,
        );
      } on FileSystemException catch (error) {
        final code = error.osError?.errorCode;
        if (code == 2 || code == 3) {
          throw AppError(
            AppErrorCategory.config,
            code: 'snapshot.notFound',
            message: target,
          );
        }
        rethrow;
      }
      // 后端返回成功却没落文件（本地目标缺文件、某些网关返回空 200）。
      if (!await file.exists()) {
        throw AppError(
          AppErrorCategory.config,
          code: 'snapshot.notFound',
          message: target,
        );
      }
      try {
        return SyncSnapshot.decode(await file.readAsBytes());
      } on FormatException catch (error) {
        throw AppError(
          AppErrorCategory.config,
          code: 'snapshot.corrupt',
          message: '${error.message} @ $target',
        );
      }
    } finally {
      await dir.delete(recursive: true);
    }
  }

  /// 读取快照，并按「冷启动 / 快照缺失」三态处理。
  ///
  /// - [targetHasPayload] 为 false（目标端目录里只有目录、没有文件）：第一次
  ///   同步，返回空快照，全量传完之后写下的那份就是基准。
  /// - 目标端有文件却没有快照：**抛 `snapshot.missing` 停下**，不自作主张。
  ///   此时按「目标端多余」的规则会把用户远端文件全删掉。
  /// - 快照损坏：原样抛 `snapshot.corrupt`，绝不降级成空快照。
  ///
  /// 预览页与运行层都必须走这一条，否则会出现「预览说要传、执行却报错」。
  Future<SyncSnapshot> loadOrColdStart({
    required bool targetHasPayload,
    required String remotePath,
  }) async {
    try {
      return await load();
    } on AppError catch (error) {
      if (error.code != 'snapshot.notFound') rethrow;
      if (!targetHasPayload) {
        return SyncSnapshot(generatedAt: DateTime.now().toUtc());
      }
      throw AppError(
        AppErrorCategory.config,
        code: 'snapshot.missing',
        message: remotePath,
      );
    }
  }

  Future<void> save(SyncSnapshot snapshot) async {
    final target = pathFor();
    final dir = await AppPaths.createTemp('qbackup_snapshot');
    try {
      final file = File(
        '${dir.path}${Platform.pathSeparator}${SyncSnapshot.fileName}',
      );
      await file.writeAsBytes(snapshot.encode(), flush: true);
      final moveFn = move;
      if (moveFn == null) {
        await (await service.upload(remote, file.path, target)).done;
        return;
      }
      final tmpTarget = '$target.tmp';
      await (await service.upload(remote, file.path, tmpTarget)).done;
      await moveFn(remote, tmpTarget, target);
    } finally {
      await dir.delete(recursive: true);
    }
  }
}
