import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/errors/auto_retry.dart';
import '../../../domain/models/remote.dart';

/// 当前远端设备的空间配额。
class RemoteQuota {
  const RemoteQuota({required this.availableBytes, this.totalBytes});

  /// 剩余可用字节。
  final int availableBytes;

  /// 总容量 = 已用 + 可用；服务端只报其中一个时为空。
  final int? totalBytes;
}

/// 远端设备的空间配额（WebDAV 的 `quota-available-bytes` / `quota-used-bytes`）。
///
/// 服务端不实现配额（不少网盘如此）时返回 null，界面整块不显示，而不是摆一个
/// 看不清含义的「-」。配额挂在设备上而不是目录上：切目录不用重取，切设备才换。
final remoteQuotaProvider = FutureProvider.family<RemoteQuota?, String>((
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

  final caps = await ref.watch(remoteServiceProvider).capabilities(remote);
  final available = caps.quotaAvailableBytes;
  if (available == null) return null;
  final used = caps.quotaUsedBytes;
  return RemoteQuota(
    availableBytes: available,
    // 只有一个值时不去猜总数：少报一个不如不报。
    totalBytes: used == null ? null : used + available,
  );
}, retry: noAutoRetry);
