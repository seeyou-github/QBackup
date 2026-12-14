import 'dart:async';
import 'dart:isolate';

import '../../core/errors/app_error.dart';
import '../../domain/models/archive.dart';
import '../../domain/run/cancellation.dart';
import 'archive_verify.dart';
import 'zip_writer.dart';

/// 压缩引擎接口（设计文档 §6.7 冻结的契约）。
///
/// 实现只有 [DartArchiveEngine]；不设备用引擎。引擎级异常按 §11 重试
/// 该压缩作业一次，重试策略由上层 [RetryPolicy] 决定。
abstract class ArchiveEngine {
  /// 创建 zip，返回字节级进度流；流结束即产物已落盘并完成校验。
  Stream<ArchiveProgress> createZip(
    ZipRequest request, {
    CancellationToken? cancel,
  });

  /// 全量解码校验（CRC / AES MAC），通过返回 true。
  Future<bool> test(String zipPath, {String? password});

  /// 解压到目录；拒绝越界路径。
  Future<void> extract(String zipPath, String destDir, {String? password});

  /// 读取条目清单。
  Future<List<ArchiveEntry>> list(String zipPath, {String? password});
}

/// 基于纯 Dart `archive` 4.7.1 的实现（ADR-A3）。
///
/// 默认在后台 Isolate 中执行，UI 只消费进度事件；测试或短作业可关闭
/// [useIsolate] 走同进程执行，行为完全一致。
class DartArchiveEngine implements ArchiveEngine {
  DartArchiveEngine({
    this.useIsolate = true,
    this.cancelPollInterval = const Duration(milliseconds: 100),
  });

  final bool useIsolate;

  /// Isolate 模式下检查取消令牌的轮询间隔：Isolate 内的压缩循环是同步阻塞的，
  /// 无法在循环中接收消息，因此取消用「杀掉 Isolate」实现。
  final Duration cancelPollInterval;

  @override
  Stream<ArchiveProgress> createZip(
    ZipRequest request, {
    CancellationToken? cancel,
  }) {
    late final StreamController<ArchiveProgress> controller;
    controller = StreamController<ArchiveProgress>(
      onListen: () {
        run(request, cancel: cancel, onProgress: controller.add).then(
          (_) {
            if (!controller.isClosed) controller.close();
          },
          onError: (Object error, StackTrace stack) {
            if (!controller.isClosed) {
              controller.addError(error, stack);
              controller.close();
            }
          },
        );
      },
    );
    return controller.stream;
  }

  /// 执行一次压缩作业并返回结果。
  ///
  /// 与 [createZip] 等价，但直接给出 Future，便于编排层串行执行多个根。
  Future<ZipWriteOutcome> run(
    ZipRequest request, {
    CancellationToken? cancel,
    void Function(ArchiveProgress progress)? onProgress,
  }) {
    if (!useIsolate) {
      return _runInline(request, cancel, onProgress);
    }
    return _runInIsolate(request, cancel, onProgress);
  }

  Future<ZipWriteOutcome> _runInline(
    ZipRequest request,
    CancellationToken? cancel,
    void Function(ArchiveProgress progress)? onProgress,
  ) async {
    try {
      return await ZipWriter(
        onProgress: onProgress ?? (_) {},
        isCancelled: cancel == null ? null : () => cancel.isCancelled,
      ).write(request);
    } catch (error) {
      throw mapArchiveError(error, path: request.outputPath);
    }
  }

  Future<ZipWriteOutcome> _runInIsolate(
    ZipRequest request,
    CancellationToken? cancel,
    void Function(ArchiveProgress progress)? onProgress,
  ) async {
    final messages = ReceivePort();
    final errors = ReceivePort();
    final completer = Completer<ZipWriteOutcome>();

    Isolate? isolate;
    Timer? poller;
    var closed = false;

    void finish() {
      if (closed) return;
      closed = true;
      poller?.cancel();
      messages.close();
      errors.close();
    }

    messages.listen((Object? message) {
      if (message is ArchiveProgress) {
        onProgress?.call(message);
        return;
      }
      if (message is ZipWriteOutcome) {
        if (!completer.isCompleted) completer.complete(message);
        isolate?.kill(priority: Isolate.immediate);
        finish();
        return;
      }
      if (message is _IsolateFailure) {
        if (!completer.isCompleted) {
          completer.completeError(
            AppError(
              message.category,
              code: message.code,
              message: message.message,
              path: message.path,
            ),
          );
        }
        isolate?.kill(priority: Isolate.immediate);
        finish();
      }
    });

    errors.listen((Object? message) {
      if (completer.isCompleted) return;
      final details = message is List ? message : const <Object?>[];
      final error = details.isEmpty ? 'isolate crashed' : '${details.first}';
      final stack = details.length > 1
          ? StackTrace.fromString('$details[1]')
          : null;
      completer.completeError(
        AppError(
          AppErrorCategory.internal,
          code: 'archive.isolate',
          message: error,
        ),
        stack,
      );
      finish();
    });

    try {
      isolate = await Isolate.spawn(
        _zipIsolateMain,
        _ZipTask(messages.sendPort, request),
        onError: errors.sendPort,
        errorsAreFatal: true,
        debugName: 'zip-writer',
      );
    } catch (error) {
      finish();
      throw mapArchiveError(error, path: request.outputPath);
    }

    if (cancel != null) {
      poller = Timer.periodic(cancelPollInterval, (_) {
        if (!cancel.isCancelled) return;
        poller?.cancel();
        isolate?.kill(priority: Isolate.immediate);
        if (!completer.isCompleted) {
          completer.completeError(
            const AppError(AppErrorCategory.cancelled, code: 'run.cancelled'),
          );
        }
        finish();
        // Isolate 被强杀时可能留下 .partial，交给调用方按 cancelled 清理。
      });
    }

    try {
      return await completer.future;
    } finally {
      finish();
    }
  }

  @override
  Future<bool> test(String zipPath, {String? password}) async {
    try {
      await verifyZip(zipPath, password: password);
      return true;
    } on AppError catch (error) {
      // 归档本身的问题（损坏/口令错/MAC 不符）都算「测试不通过」；
      // 磁盘与权限问题属于环境故障，继续向上抛。
      const archiveIssues = {
        AppErrorCategory.integrity,
        AppErrorCategory.auth,
        AppErrorCategory.archive,
      };
      if (archiveIssues.contains(error.category)) return false;
      rethrow;
    }
  }

  @override
  Future<void> extract(String zipPath, String destDir, {String? password}) =>
      extractZip(zipPath, destDir, password: password);

  @override
  Future<List<ArchiveEntry>> list(String zipPath, {String? password}) =>
      listZip(zipPath, password: password);
}

/// Isolate 入口的消息载体。
class _ZipTask {
  _ZipTask(this.sendPort, this.request);

  final SendPort sendPort;
  final ZipRequest request;
}

/// 可跨 Isolate 传递的错误描述（[AppError] 本身没有序列化约束，
/// 这里显式拆成字段，避免依赖对象复制的实现细节）。
class _IsolateFailure {
  const _IsolateFailure(this.category, this.code, this.message, this.path);

  final AppErrorCategory category;
  final String? code;
  final String? message;

  /// 出问题的具体文件：跨 isolate 后也要能说出「哪个文件读不了」。
  final String? path;
}

Future<void> _zipIsolateMain(_ZipTask task) async {
  final send = task.sendPort;
  try {
    final outcome = await ZipWriter(onProgress: send.send).write(task.request);
    send.send(outcome);
  } catch (error) {
    final mapped = mapArchiveError(error, path: task.request.outputPath);
    send.send(
      _IsolateFailure(
        mapped.category,
        mapped.code,
        mapped.message,
        mapped.path,
      ),
    );
  }
}
