import '../../core/errors/app_error.dart';
import '../../domain/models/remote.dart';
import '../../domain/models/remote_capabilities.dart';
import '../../domain/models/remote_config.dart';
import '../../domain/models/remote_entry.dart';
import '../../domain/models/remote_storage_quota.dart';
import '../../domain/services/remote_service.dart';
import '../local/local_remote_service.dart';

/// 按 [RemoteConfig.kind] 把调用路由到具体后端。
///
/// 流水线（差异/传输/校验/压缩）只持有一个 [RemoteService]，而任务目标可能是
/// WebDAV 也可能是本机文件夹，所以在注入点做一次路由，比在每处调用点判断类型
/// 更不容易漏。
class RoutingRemoteService
    implements
        RemoteService,
        RemoteFileRemover,
        RemoteFileMover,
        RemoteFileCopier,
        RemoteRangeReader,
        RemoteTransferAbort,
        RemoteQuotaReader,
        RemotePreflight,
        RemoteUploadBatchUploader,
        RemoteUploadBatchControl,
        RemoteTempCleaner {
  RoutingRemoteService({required this.webdav, required this.local, this.lan});

  final RemoteService webdav;
  final LocalRemoteService local;

  /// 局域网后端：可选是为了让只测 WebDAV/本地的旧用例不必构造它。
  final RemoteService? lan;

  RemoteService _for(RemoteConfig cfg) => switch (cfg.kind) {
    RemoteKind.local => local,
    RemoteKind.webdav => webdav,
    RemoteKind.lan =>
      lan ??
          (throw const AppError(
            AppErrorCategory.config,
            code: 'remote.lan.unavailable',
            message: 'LAN backend is not configured',
          )),
  };

  @override
  Future<RemoteCapabilities> capabilities(RemoteConfig cfg) =>
      _for(cfg).capabilities(cfg);

  @override
  Future<RemoteStorageQuota?> readQuota(RemoteConfig cfg) {
    final backend = _for(cfg);
    final reader = backend is RemoteQuotaReader
        ? backend as RemoteQuotaReader
        : null;
    if (reader == null) return Future.value(null);
    return reader.readQuota(cfg);
  }

  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) =>
      _for(cfg).list(cfg, path);

  @override
  Future<void> mkdir(RemoteConfig cfg, String path) =>
      _for(cfg).mkdir(cfg, path);

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
  }) => _for(cfg).upload(
    cfg,
    localPath,
    remotePath,
    onProgress: onProgress,
    onSourceChunk: onSourceChunk,
    onSourceRestart: onSourceRestart,
  );

  @override
  Future<TransferHandle> uploadBatch(
    RemoteConfig cfg,
    String localPath,
    String remotePath,
    RemoteUploadBatch batch, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
  }) => uploadWithBatch(
    _for(cfg),
    cfg,
    localPath,
    remotePath,
    batch,
    onProgress: onProgress,
    onSourceChunk: onSourceChunk,
    onSourceRestart: onSourceRestart,
  );

  @override
  Future<void> setUploadBatchState(
    RemoteConfig cfg,
    String batchId,
    RemoteUploadBatchState state,
  ) async {
    final backend = _for(cfg);
    final control = backend is RemoteUploadBatchControl
        ? backend as RemoteUploadBatchControl
        : null;
    if (control == null) return;
    await control.setUploadBatchState(cfg, batchId, state);
  }

  @override
  Future<void> cleanupTemp(RemoteConfig cfg, String path) async {
    if (cfg.kind != RemoteKind.lan) return;
    final backend = _for(cfg);
    final cleaner = backend is RemoteTempCleaner
        ? backend as RemoteTempCleaner
        : null;
    if (cleaner == null) return;
    await cleaner.cleanupTemp(cfg, path);
  }

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) => _for(cfg).download(cfg, remotePath, localPath, onProgress: onProgress);

  @override
  Future<List<int>> readRange(
    RemoteConfig cfg,
    String path,
    int offset,
    int length,
  ) {
    final backend = _for(cfg);
    final reader = backend is RemoteRangeReader
        ? backend as RemoteRangeReader
        : null;
    if (reader == null) {
      throw UnsupportedError('Remote backend does not support range reads');
    }
    return reader.readRange(cfg, path, offset, length);
  }

  @override
  Future<void> delete(RemoteConfig cfg, String path) {
    final backend = _for(cfg);
    // RemoteService 与 RemoteFileRemover 无继承关系，Dart 不做类型提升，
    // 必须显式 as 才能拿到 delete 的静态类型。
    final remover = backend is RemoteFileRemover
        ? backend as RemoteFileRemover
        : null;
    if (remover == null) {
      throw UnsupportedError('Remote backend does not support delete');
    }
    return remover.delete(cfg, path);
  }

  @override
  Future<void> move(RemoteConfig cfg, String from, String to) {
    final backend = _for(cfg);
    final mover = backend is RemoteFileMover
        ? backend as RemoteFileMover
        : null;
    if (mover == null) {
      throw UnsupportedError('Remote backend does not support move');
    }
    return mover.move(cfg, from, to);
  }

  @override
  Future<void> copy(RemoteConfig cfg, String from, String to) {
    final backend = _for(cfg);
    final copier = backend is RemoteFileCopier
        ? backend as RemoteFileCopier
        : null;
    if (copier == null) {
      throw UnsupportedError('Remote backend does not support copy');
    }
    return copier.copy(cfg, from, to);
  }

  @override
  Future<void> prepare(
    RemoteConfig cfg, {
    void Function(LanStage stage)? onStage,
    bool forcePair = false,
  }) async {
    if (cfg.kind != RemoteKind.lan) return;
    final backend = _for(cfg);
    if (backend is RemotePreflight) {
      await (backend as RemotePreflight).prepare(
        cfg,
        onStage: onStage,
        forcePair: forcePair,
      );
    }
  }

  /// 取消要立刻生效，所以不按 cfg 路由：直接把所有后端的在途连接都断掉。
  /// 本机后端没有在途连接，忽略即可。
  @override
  void abortTransfers() {
    for (final backend in [webdav, lan]) {
      if (backend is RemoteTransferAbort) {
        (backend as RemoteTransferAbort).abortTransfers();
      }
    }
  }
}
