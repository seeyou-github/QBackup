import 'remote.dart';
import 'remote_capabilities.dart';
import 'remote_entry.dart';

/// 远端操作的统一接口（设计文档 §8.1）。
abstract class RemoteService {
  Future<RemoteCapabilities> capabilities(RemoteConfig cfg);

  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path);

  Future<void> mkdir(RemoteConfig cfg, String path);

  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath,
  );

  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath,
  );
}

/// 单个传输任务的句柄；[done] 完成即传输成功，失败经 [done] 抛出。
class TransferHandle {
  TransferHandle({
    required this.remotePath,
    required this.localPath,
    required Future<void> done,
  }) : _done = done;

  final String remotePath;
  final String localPath;
  final Future<void> _done;

  Future<void> get done => _done;
}
