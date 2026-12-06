import '../domain/models/transfer_settings.dart';

/// CLI 内的传输参数覆盖。
///
/// 正常运行时并发/段长来自「我的 → 设置 → 传输」；CLI 要对比「串行 vs 并发」
/// 就必须能在一次进程里换参数。`WebDavRemoteService` 是每次传输现读设置的，
/// 所以改这个变量立刻生效，不用重建服务（重建会 `close()` 掉在途连接）。
///
/// 只给 CLI 用：整个进程只有一个容器、一份配置，可变全局是可控的。
TransferSettings? cliTransferOverride;

/// CLI 的出厂段长。
///
/// 应用的出厂值已经改成「不分段」，但 CLI selftest 要覆盖分段/段级续传路线，
/// 所以这里仍按 10MiB 切段。`--segment-size` 与场景里的 `segmentSize` 照样能覆盖。
const int cliDefaultSegmentSizeBytes = 10 * 1024 * 1024;

/// 当前生效的传输参数：有覆盖用覆盖，否则 CLI 出厂值。
TransferSettings get cliTransferSettings =>
    cliTransferOverride ??
    const TransferSettings(segmentSizeBytes: cliDefaultSegmentSizeBytes);

/// 改覆盖值；传 null 恢复默认。
void setCliTransferOverride(TransferSettings? value) {
  cliTransferOverride = value;
}
