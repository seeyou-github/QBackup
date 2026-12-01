/// Riverpod 3 默认会对失败的 provider 自动重试（最多 10 次，200ms→6.4s 指数退避），
/// 重试期间状态是 `AsyncLoading`（内部带 error），界面表现为一直“加载中”，
/// 用户看不到失败原因；而且它对授权类错误同样会无差别重试，
/// 与本项目设计文档 §11.2 的重试矩阵（auth/tls/disk 不重试）冲突。
///
/// 因此全局关闭 Riverpod 层的自动重试，重试语义统一由
/// `domain/retry/retry_policy.dart` 负责，错误直接进入 `AsyncError`
/// 交由页面展示“加载失败 + 重试”入口。
Duration? noAutoRetry(int retryCount, Object error) => null;
