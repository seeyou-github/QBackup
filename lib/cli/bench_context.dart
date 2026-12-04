import '../domain/models/transfer_settings.dart';

/// CLI 内的传输参数覆盖。
///
/// 正常运行时并发/段长来自「我的 → 设置 → 传输」；CLI 要对比「串行 vs 并发」
/// 就必须能在一次进程里换参数。`WebDavRemoteService` 是每次传输现读设置的，
/// 所以改这个变量立刻生效，不用重建服务（重建会 `close()` 掉在途连接）。
///
/// 只给 CLI 用：整个进程只有一个容器、一份配置，可变全局是可控的。
TransferSettings? cliTransferOverride;

/// 当前生效的传输参数：有覆盖用覆盖，否则出厂值。
TransferSettings get cliTransferSettings =>
    cliTransferOverride ?? const TransferSettings();

/// 改覆盖值；传 null 恢复默认。
void setCliTransferOverride(TransferSettings? value) {
  cliTransferOverride = value;
}
