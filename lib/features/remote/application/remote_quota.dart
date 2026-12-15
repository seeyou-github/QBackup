import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/errors/auto_retry.dart';
import '../../../domain/models/remote_storage_quota.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/services/remote_service.dart';

/// 远端设备的空间配额。
///
/// 优先走专用容量接口（目前只有 TeraCloud 的 [RemoteQuotaReader] 实现）；
/// 其它通用 WebDAV 服务端若在根目录 PROPFIND 里返回了 RFC 4331 的配额属性，
/// 则用 available + used 兜底。两边都拿不到就返回 null，界面整块不显示。
final remoteQuotaProvider = FutureProvider.family<RemoteStorageQuota?, String>((
  ref,
  remoteId,
) async {
  final remotes = await ref.watch(remotesProvider.future);
  RemoteConfig? remote;
  for (final candidate in remotes) {
    if (candidate.id == remoteId) {
      remote = candidate;
      break;
    }
  }
  if (remote == null) return null;

  final service = ref.watch(remoteServiceProvider);
  // RemoteService 与 RemoteQuotaReader 没有继承关系，Dart 不做类型提升，
  // 必须显式转换。
  final reader = service is RemoteQuotaReader
      ? service as RemoteQuotaReader
      : null;
  if (reader != null) {
    final quota = await reader.readQuota(remote);
    if (quota != null) return quota;
  }
  final caps = await service.capabilities(remote);
  final available = caps.quotaAvailableBytes;
  final used = caps.quotaUsedBytes;
  if (available == null || used == null) return null;
  final total = available + used;
  if (total <= 0) return null;
  return RemoteStorageQuota(totalBytes: total, usedBytes: used);
}, retry: noAutoRetry);

/// 容量显示格式：与参考脚本一致固定两位小数，单位到 PB。
String formatQuotaBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
  var value = bytes < 0 ? 0.0 : bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(2)} ${units[unit]}';
}
