import 'dart:io';

import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/models/remote.dart';
import '../../domain/services/remote_service.dart';

/// 一个待上传项：本地文件 + 远端目标路径。
class RemoteUploadItem {
  const RemoteUploadItem({
    required this.localPath,
    required this.remotePath,
    required this.size,
  });

  final String localPath;
  final String remotePath;

  /// 本地文件大小；读不出来时为 0（这一项仍然会尝试上传）。
  final int size;
}

/// 上传结果：成功/失败个数，失败时带上第一个错误码。
class RemoteUploadOutcome {
  const RemoteUploadOutcome({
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

/// 本地文件上传到远端（远端页的「上传」）。
///
/// 以前这段逻辑直接写在页面里：整批传完才返回、没有进度、不能取消，进度页
/// 里也看不到。抽出来以后由传输任务链统一跑，页面点完就能走开。
class RemoteUploadService {
  RemoteUploadService({
    required this.service,
    required this.remote,
    this.isCancelled,
    this.batchBuilder,
  });

  final RemoteService service;
  final RemoteConfig remote;
  final bool Function()? isCancelled;

  /// 按本次实际要传的清单生成上传批次信息（局域网接收端进度页展示用）。
  final RemoteUploadBatch Function(List<RemoteUploadItem> items)? batchBuilder;

  /// 把「本地文件 → 远端路径」清单补上文件大小。
  ///
  /// 进度按字节算才准（一个 4GB 的视频和一个 4KB 的说明文件不能各算一步），
  /// 所以先 stat 一遍；读不出大小就记 0，这一项照样上传，只是不参与字节分母。
  Future<List<RemoteUploadItem>> plan(
    List<({String local, String remote})> files,
  ) async {
    final items = <RemoteUploadItem>[];
    for (final file in files) {
      if (isCancelled?.call() ?? false) break;
      var size = 0;
      try {
        size = await File(file.local).length();
      } on FileSystemException {
        // 文件在列举之后被删/被占用：交给上传那一步报错，这里只少一个分母。
      }
      items.add(
        RemoteUploadItem(
          localPath: file.local,
          remotePath: file.remote,
          size: size,
        ),
      );
    }
    return items;
  }

  /// 逐个上传；单文件失败不中断整批，最后统一汇报。
  Future<RemoteUploadOutcome> run(
    List<RemoteUploadItem> items, {
    void Function(RemoteUploadItem item, bool ok)? onFile,
    void Function(RemoteUploadItem item, int doneBytes)? onBytes,
  }) async {
    final batch = batchBuilder?.call(items);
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
      // 网络抖动自动重试一次：整文件 PUT 只能重传这一个文件，其余文件的
      // 进度不受影响。
      var attempt = 0;
      while (true) {
        attempt++;
        try {
          final handle = await uploadWithBatch(
            service,
            remote,
            item.localPath,
            item.remotePath,
            batch,
            onProgress: (done) => onBytes?.call(item, done),
          );
          await handle.done;
          done++;
          bytes += item.size;
          onFile?.call(item, true);
          break;
        } on AppError catch (error) {
          // 取消会强行断掉在途连接，正在传的那个文件必然抛网络错误；它不是
          // 「上传失败」，既不该记进 failed，也不该触发 onFile(false)。
          if (isCancelled?.call() ?? false) {
            cancelled = true;
            break;
          }
          if (attempt == 1 && error.category == AppErrorCategory.network) {
            // 自动重试一次：把分类、错误码与完整 message 都记下来，复现时能
            // 直接看到重试是因为什么发生的。
            AppLogger.instance.warn('transfer', 'upload.retry', {
              'path': item.remotePath,
              'category': error.category.name,
              'code': error.code ?? '',
              'message': error.message ?? '',
            });
            continue;
          }
          failed++;
          errorCode ??= error.code ?? 'remote.uploadFailed';
          errorMessage ??= error.message ?? error.toString();
          onFile?.call(item, false);
          break;
        } on Object catch (error) {
          if (isCancelled?.call() ?? false) {
            cancelled = true;
            break;
          }
          // 裸 IO/流异常按网络抖动处理，同样只自动重试一次。
          if (attempt == 1) {
            AppLogger.instance.warn('transfer', 'upload.retry', {
              'path': item.remotePath,
              'type': '${error.runtimeType}',
              'message': '$error',
            });
            continue;
          }
          failed++;
          errorCode ??= 'remote.uploadFailed';
          errorMessage ??= '$error';
          onFile?.call(item, false);
          break;
        }
      }
      if (cancelled) break;
    }
    return RemoteUploadOutcome(
      done: done,
      failed: failed,
      bytes: bytes,
      // 取消不是「失败」，但界面得知道这次没跑完，所以照样带错误码回去。
      errorCode: cancelled ? 'run.cancelled' : (failed > 0 ? errorCode : null),
      errorMessage: cancelled ? null : errorMessage,
    );
  }
}
