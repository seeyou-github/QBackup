import 'dart:io';

import '../../core/app_paths.dart';
import '../../core/errors/app_error.dart';
import '../../domain/models/remote.dart';
import '../../domain/rules/path_utils.dart';
import '../../domain/services/remote_service.dart';
import 'manifest.dart';

typedef ManifestMove = Future<void> Function(
  RemoteConfig cfg,
  String from,
  String to,
);

/// 清单读写（设计文档 §6.6）：本地临时文件 → PUT `.tmp` → MOVE 原子替换，
/// 读取时下载到临时目录后解码；不存在视为无清单。
class ManifestStore {
  ManifestStore({
    required this.service,
    required this.remote,
    required this.remoteRoot,
    this.move,
  });

  final RemoteService service;
  final RemoteConfig remote;
  final String remoteRoot;
  final ManifestMove? move;

  String pathFor(String taskId) => PathUtils.join(
    PathUtils.join(remoteRoot, VerifyManifest.directory),
    VerifyManifest.fileNameFor(taskId),
  );

  Future<void> save(VerifyManifest manifest) async {
    final target = pathFor(manifest.taskId);
    final dir = await AppPaths.createTemp('qbackup_manifest');
    try {
      final file = File(
        '${dir.path}${Platform.pathSeparator}'
        '${VerifyManifest.fileNameFor(manifest.taskId)}',
      );
      await file.writeAsBytes(manifest.encode(), flush: true);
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

  /// 读取清单；不存在或内容损坏（gzip/JSON 非法）都返回 null，
  /// 由上层整份重写。损坏时**不能**返回空清单——那会把远端残留条目一并抹掉。
  Future<VerifyManifest?> load(String taskId) async {
    final target = pathFor(taskId);
    final dir = await AppPaths.createTemp('qbackup_manifest');
    try {
      final file = File(
        '${dir.path}${Platform.pathSeparator}'
        '${VerifyManifest.fileNameFor(taskId)}',
      );
      try {
        await (await service.download(remote, target, file.path)).done;
      } on AppError catch (error) {
        // WebDAV 404 与本地目标缺文件都归到「还没清单」。
        if (error.code == 'webdav.notFound' || error.code == 'local.notFound') {
          return null;
        }
        rethrow;
      } on PathNotFoundException {
        // 本地设备目标走 File.copy，源文件不存在时抛的是这个而不是 AppError。
        // 首次运行（远端还没有清单）就落在这里——不能让它把整次运行打断。
        return null;
      } on FileSystemException catch (error) {
        // Windows 上个别场景抛的是 ERROR_PATH_NOT_FOUND(3) 而非 ENOENT。
        final code = error.osError?.errorCode;
        if (code == 2 || code == 3) return null;
        rethrow;
      }
      try {
        // 后端返回成功却没落文件（本地目标缺文件、某些 WebDAV 网关返回空
        // 200）时按「还没清单」处理，不能让它抛出去把整次运行打断。
        if (!await file.exists()) return null;
        return VerifyManifest.decode(await file.readAsBytes());
      } on FormatException {
        return null;
      }
    } finally {
      await dir.delete(recursive: true);
    }
  }
}
