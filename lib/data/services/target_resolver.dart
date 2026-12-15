import '../../domain/models/remote.dart';
import '../../domain/models/remote_config.dart';
import '../repos/remote_repository.dart';

/// 「本地设备」的内置 id。
///
/// 本机文件夹没有设备行（用户不需要"添加"它），任务表里只存这个占位 id，
/// 真正的目标目录在 [LocalTarget.path] 里。
const localRemoteId = 'local';

/// 把任务里的远端目标解析成一份可直接喂给 [RemoteService] 的配置。
///
/// `local` 目标没有设备行，用目标路径现场合成；WebDAV / LAN 走仓库查询。
Future<RemoteConfig?> resolveTargetConfig(
  RemoteRepository remotes,
  RemoteTarget target,
) async => switch (target) {
  LocalTarget(:final path) => RemoteConfig(
    id: localRemoteId,
    name: 'local',
    kind: RemoteKind.local,
    local: LocalRemoteConfig(rootPath: path),
  ),
  WebDavTarget(:final remoteId) => await remotes.findById(remoteId),
  LanTarget(:final deviceId) => await remotes.findById(deviceId),
};

/// 配置是否足以执行：对应类型的子配置必须齐备。
bool isUsableTargetConfig(RemoteConfig? cfg) => switch (cfg?.kind) {
  null => false,
  RemoteKind.webdav => cfg!.webdav != null,
  RemoteKind.lan =>
    cfg!.lan != null &&
        cfg.lan!.fingerprint.trim().isNotEmpty &&
        cfg.lan!.hasPairingCode,
  RemoteKind.local => (cfg!.local?.rootPath ?? '').trim().isNotEmpty,
};
