import '../../domain/models/task.dart';

/// 校验级别（设计文档 §6.6 四级）。
enum VerifyLevel {
  /// L1：size（mtime 窗口在差异阶段已判定）。
  l1,

  /// L2：服务端哈希（`OC-Checksum`）。
  l2,

  /// L3：哈希清单兜底 + 抽样回读。
  l3,

  /// L4：严格回读（全量分段比对）。
  l4,
}

/// 用户可选的校验强度。
enum VerifyMode {
  /// 默认：能省则省。有服务端哈希就比哈希，否则抽样回读前缀。
  fast,

  /// 严格：逐个全量回读比对。开销随待校验字节线性增长，
  /// 大任务可能把上传耗时翻倍，由用户在「我的」里显式开启。
  strict,
}

/// 单个文件的校验手段。
enum VerifyStrategy {
  /// 只比大小，不回读（L1）。
  size,

  /// 比服务端返回的哈希（L2）。
  serverChecksum,

  /// 回读前缀样本（L3）。
  sampledReadback,

  /// 分段全量回读（L4）。
  fullReadback,

  /// 无服务端哈希且不支持 Range：本次无法校验，交给清单在下次运行兜底。
  unavailable,
}

/// 矩阵判定结果。
class VerifyDecision {
  const VerifyDecision(this.level, this.strategy);

  final VerifyLevel level;
  final VerifyStrategy strategy;

  bool get canVerify => strategy != VerifyStrategy.unavailable;
}

/// 校验矩阵：把「策略 + 用户强度 + 服务端能力」映射为具体手段。
///
/// | 策略 | 服务端哈希 | 严格 | Range | 结果 |
/// |---|---|---|---|---|
/// | size | * | 关 | * | L1 size |
/// | size | * | 开 | 支持 | L4 全量回读（内部用 sha256 比对） |
/// | md5/sha256 | 有 | * | * | L2 服务端哈希 |
/// | md5/sha256 | 无 | 关 | 支持 | L3 抽样回读 |
/// | md5/sha256 | 无 | 开 | 支持 | L4 全量回读 |
/// | md5/sha256 | 无 | * | 不支持 | 无法校验（unchecked） |
class VerifyMatrix {
  const VerifyMatrix();

  /// 抽样回读的样本长度（L3）。
  static const sampleBytes = 64 * 1024;

  /// 全量回读的分段长度（L4）：一次 Range 请求拉一段，边拉边增量哈希，
  /// 不把整个文件读进内存。
  static const fullReadChunkBytes = 8 * 1024 * 1024;

  /// 非严格模式下最多回读多少个文件（其余记 unchecked，避免拖垮运行）。
  static const defaultMaxReadbacks = 3;

  VerifyDecision decide({
    required ChecksumPolicy policy,
    required VerifyMode mode,
    required bool hasServerChecksum,
    required bool canReadRange,
  }) {
    final strict = mode == VerifyMode.strict;
    if (policy == ChecksumPolicy.size) {
      // size 策略本无哈希可依；严格模式退化为「本地算 sha256、远端全量回读
      // 后也算 sha256」，这是唯一能证明内容一致的路径。
      if (strict && canReadRange) {
        return const VerifyDecision(
          VerifyLevel.l4,
          VerifyStrategy.fullReadback,
        );
      }
      return const VerifyDecision(VerifyLevel.l1, VerifyStrategy.size);
    }
    if (hasServerChecksum) {
      return const VerifyDecision(
        VerifyLevel.l2,
        VerifyStrategy.serverChecksum,
      );
    }
    if (!canReadRange) {
      return const VerifyDecision(VerifyLevel.l3, VerifyStrategy.unavailable);
    }
    return strict
        ? const VerifyDecision(VerifyLevel.l4, VerifyStrategy.fullReadback)
        : const VerifyDecision(VerifyLevel.l3, VerifyStrategy.sampledReadback);
  }
}
