import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/models/remote.dart';
import '../../domain/models/remote_entry.dart';
import '../../domain/services/remote_service.dart';
import '../webdav/range_download.dart';

/// 一个待下载项：远端条目 + 落到本地的绝对路径。
class RemoteDownloadItem {
  const RemoteDownloadItem({required this.entry, required this.localPath});

  final RemoteEntry entry;
  final String localPath;

  int get size => entry.size;
}

/// 下载结果：成功/失败个数，失败时带上第一个错误码。
class RemoteDownloadOutcome {
  const RemoteDownloadOutcome({
    required this.done,
    required this.failed,
    required this.bytes,
    this.errorCode,
    this.errorMessage,
  });

  final int done;
  final int failed;
  final int bytes;
  final String? errorCode;

  /// 第一个失败的完整描述（HTTP 状态 / 响应体 / 套接字错误），供错误弹框展示。
  final String? errorMessage;

  bool get hasFailures => failed > 0;
}

/// 远端条目下载到本地目录（远端页的「下载」）。
///
/// 之前这段逻辑直接写在页面里：没有进度、不能取消、也看不到失败在哪。
/// 抽出来以后由进度页统一展示，界面关掉/切页也不会中断。
class RemoteDownloadService {
  RemoteDownloadService({
    required this.service,
    required this.remote,
    required this.targetDir,
    this.isCancelled,
    this.isPausing,
  });

  final RemoteService service;
  final RemoteConfig remote;
  final String targetDir;
  final bool Function()? isCancelled;

  /// 这次停止是「暂停」而不是「取消」：断连后保留 `.partial`，继续时续传。
  final bool Function()? isPausing;

  /// 展开目录，得到「远端文件 → 本地路径」清单（目录本身不下载，但目录会建出来）。
  ///
  /// 目录（包括空目录）在计划阶段就按远端结构建出来：下载文件夹（包括拖到
  /// 资源管理器导出）时，空文件夹也应该落地，而不是只在有文件时才顺带出现。
  Future<List<RemoteDownloadItem>> plan(List<RemoteEntry> roots) async {
    final items = <RemoteDownloadItem>[];
    Future<void> walk(RemoteEntry entry, String localPath) async {
      if (isCancelled?.call() ?? false) return;
      if (!entry.isDirectory) {
        items.add(RemoteDownloadItem(entry: entry, localPath: localPath));
        return;
      }
      try {
        await Directory(localPath).create(recursive: true);
      } on Object {
        if (isCancelled?.call() ?? false) return;
        rethrow;
      }
      final List<RemoteEntry> children;
      try {
        children = await service.list(remote, entry.path);
      } on Object {
        // 取消时底层连接是被强行断掉的，列举会以网络错误冒出来——那不是失败，
        // 上层按「已取消」处理就行，别报一个看不懂的 remote.downloadFailed。
        if (isCancelled?.call() ?? false) return;
        rethrow;
      }
      for (final child in children) {
        await walk(child, p.join(localPath, child.name));
      }
    }

    for (final root in roots) {
      await walk(root, p.join(targetDir, root.name));
    }
    return items;
  }

  /// 逐个下载；单文件失败不中断整批，最后统一汇报。
  Future<RemoteDownloadOutcome> run(
    List<RemoteDownloadItem> items, {
    void Function(RemoteDownloadItem item, bool ok)? onFile,
    void Function(RemoteDownloadItem item, int doneBytes)? onBytes,
  }) async {
    var done = 0;
    var failed = 0;
    var bytes = 0;
    var cancelled = false;
    String? errorCode;
    String? errorMessage;
    for (final item in items) {
      if (isCancelled?.call() ?? false) {
        cancelled = true;
        break;
      }
      // 网络抖动自动重试一次：下载会从 `.partial` / 已完成分段续传，已完成
      // 的文件也不会重做，所以重试不丢进度。
      var attempt = 0;
      while (true) {
        attempt++;
        try {
          await Directory(p.dirname(item.localPath)).create(recursive: true);
          final handle = await service.download(
            remote,
            item.entry.path,
            item.localPath,
            onProgress: (done) => onBytes?.call(item, done),
          );
          await handle.done;
          done++;
          bytes += item.size;
          onFile?.call(item, true);
          break;
        } on AppError catch (error) {
          // 取消会强行断掉在途连接，正在下的那个文件必然抛网络错误；它不是
          // 「下载失败」，既不该记进 failed，也不该触发 onFile(false)。
          if (isCancelled?.call() ?? false) {
            cancelled = true;
            // 暂停保留 .partial，继续时 RangeDownloader 从这里续；只有「取消」
            // 才是这次不要了，把半成品清掉。网络失败/进程被杀同样保留。
            if (!(isPausing?.call() ?? false)) {
              await discardDownloadPartials(item.localPath);
            }
            break;
          }
          if (attempt == 1 && error.category == AppErrorCategory.network) {
            AppLogger.instance.warn('transfer', 'download.retry', {
              'path': item.entry.path,
              'category': error.category.name,
              'code': error.code ?? '',
              'message': error.message ?? '',
            });
            continue;
          }
          failed++;
          errorCode ??= error.code ?? 'remote.downloadFailed';
          errorMessage ??= error.message ?? error.toString();
          onFile?.call(item, false);
          break;
        } on Object catch (error) {
          if (isCancelled?.call() ?? false) {
            cancelled = true;
            if (!(isPausing?.call() ?? false)) {
              await discardDownloadPartials(item.localPath);
            }
            break;
          }
          // 裸 IO/流异常按网络抖动处理，同样只自动重试一次。
          if (attempt == 1) {
            AppLogger.instance.warn('transfer', 'download.retry', {
              'path': item.entry.path,
              'type': '${error.runtimeType}',
              'message': '$error',
            });
            continue;
          }
          failed++;
          errorCode ??= 'remote.downloadFailed';
          errorMessage ??= '$error';
          onFile?.call(item, false);
          break;
        }
      }
      if (cancelled) break;
    }
    return RemoteDownloadOutcome(
      done: done,
      failed: failed,
      bytes: bytes,
      // 取消不是「失败」，但界面得知道这次没跑完，所以照样带错误码回去。
      errorCode: cancelled ? 'run.cancelled' : (failed > 0 ? errorCode : null),
      errorMessage: cancelled ? null : errorMessage,
    );
  }
}
