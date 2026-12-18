import '../../domain/models/remote.dart';
import '../../domain/models/remote_capabilities.dart';
import '../../domain/models/remote_entry.dart';
import '../../domain/services/remote_service.dart';
import '../lan/client.dart';

/// 局域网远端（接收端由对端设备担任）：把现有同步流水线的调用转给 [LanClient]。
///
/// 上传/下载的 MD5 校验都在 [LanClient] 内完成，`handle.done` 完成即代表
/// 接收端已校验通过并原子落盘（上传）或本地已落盘复验（下载）。
class LanRemoteService
    implements
        RemoteService,
        RemoteFileRemover,
        RemoteFileMover,
        RemoteFileCopier,
        RemoteTransferAbort,
        RemotePreflight,
        RemoteUploadBatchUploader,
        RemoteUploadBatchControl,
        RemoteTempCleaner {
  LanRemoteService({required this.client});

  final LanClient client;

  @override
  Future<RemoteCapabilities> capabilities(RemoteConfig cfg) async {
    await client.prepare(cfg);
    return const RemoteCapabilities(canWrite: true, server: 'Sync LAN');
  }

  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) =>
      client.list(cfg, path);

  @override
  Future<void> mkdir(RemoteConfig cfg, String path) => client.mkdir(cfg, path);

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
  }) => client.upload(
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
  }) => client.upload(
    cfg,
    localPath,
    remotePath,
    onProgress: onProgress,
    onSourceChunk: onSourceChunk,
    onSourceRestart: onSourceRestart,
    batch: batch,
  );

  @override
  Future<void> setUploadBatchState(
    RemoteConfig cfg,
    String batchId,
    RemoteUploadBatchState state,
  ) => client.setUploadBatchState(cfg, batchId, state);

  @override
  Future<void> cleanupTemp(RemoteConfig cfg, String path) =>
      client.cleanupTemp(cfg, path);

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) => client.download(cfg, remotePath, localPath, onProgress: onProgress);

  @override
  Future<void> delete(RemoteConfig cfg, String path) =>
      client.delete(cfg, path);

  @override
  Future<void> move(RemoteConfig cfg, String from, String to) =>
      client.move(cfg, from, to);

  @override
  Future<void> copy(RemoteConfig cfg, String from, String to) =>
      client.copy(cfg, from, to);

  @override
  Future<void> prepare(
    RemoteConfig cfg, {
    void Function(LanStage stage)? onStage,
    bool forcePair = false,
  }) => client.prepare(cfg, onStage: onStage, forcePair: forcePair);

  @override
  void abortTransfers() => client.abortAll();
}
