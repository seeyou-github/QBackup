import 'compress_config.dart';

/// 压缩作业阶段（设计文档 §6.7「进度模型」）。
enum ArchivePhase {
  /// 写入 zip：读取源文件 → deflate → 加密 → 落盘。
  compress,

  /// 生成后立即全量解码校验（CRC + AES MAC）。
  verify,

  /// 已重命名到最终路径。
  done,
}

/// 一个待写入 zip 的条目计划。
///
/// [entryName] 统一使用 `/` 分隔，并保留根前缀（`<root>/...`），
/// 这样解压后能还原出原有的目录结构。
class ZipEntryPlan {
  const ZipEntryPlan({
    required this.srcPath,
    required this.entryName,
    required this.size,
    this.modifiedAt,
    this.store = false,
    this.isDirectory = false,
  });

  /// 目录条目：没有源文件、内容为空，`entryName` 以 `/` 结尾。
  ///
  /// 空文件夹压出来的包里只有这一个条目，解压时据此还原空目录；
  /// 没有它的话产物就是一个空 zip，解压后什么都没有。
  const ZipEntryPlan.directory({required this.entryName})
    : srcPath = '',
      size = 0,
      modifiedAt = null,
      store = true,
      isDirectory = true;

  /// 本地源文件绝对路径。
  final String srcPath;

  /// 归档内条目名（`/` 分隔，保留根前缀）。
  final String entryName;

  /// 源文件字节数，作为总进度分母。
  final int size;

  /// 源文件修改时间，写入 zip 条目以保留时间戳。
  final DateTime? modifiedAt;

  /// 已压缩类型直存（不再 deflate），由后缀清单与压缩设置决定。
  final bool store;

  /// 这是不是一个目录条目（空文件夹占位），写入时不读任何源文件。
  final bool isDirectory;
}

/// 字节级进度事件。
///
/// 全部数值来自真实字节计数（读取源文件 / 写入产物），不做文本解析；
/// 速度与 ETA 由 UI 侧按事件时间戳推导（§6.7）。
class ArchiveProgress {
  const ArchiveProgress({
    required this.phase,
    required this.entryName,
    required this.entryBytes,
    required this.entryTotal,
    required this.overallBytes,
    required this.totalInputBytes,
    required this.filesDone,
    required this.filesTotal,
  });

  /// 作业起始态：还没有读入任何字节。
  factory ArchiveProgress.start(int filesTotal, int totalInputBytes) =>
      ArchiveProgress(
        phase: ArchivePhase.compress,
        entryName: '',
        entryBytes: 0,
        entryTotal: 0,
        overallBytes: 0,
        totalInputBytes: totalInputBytes,
        filesDone: 0,
        filesTotal: filesTotal,
      );

  final ArchivePhase phase;

  /// 当前处理中的条目名；阶段切换或全部完成时为空串。
  final String entryName;

  /// 当前条目已读入字节数。
  final int entryBytes;

  /// 当前条目总字节数。
  final int entryTotal;

  /// 整个作业已读入字节数。
  final int overallBytes;

  /// 整个作业的输入字节总数（各条目 size 之和）。
  final int totalInputBytes;

  final int filesDone;
  final int filesTotal;

  /// 0~1 的整体完成比例，用于进度条与阶段权重计算。
  double get fraction {
    if (phase == ArchivePhase.done) return 1;
    if (totalInputBytes <= 0) {
      return filesTotal <= 0 ? 0 : filesDone / filesTotal;
    }
    final value = overallBytes / totalInputBytes;
    return value.clamp(0.0, 1.0);
  }

  @override
  String toString() =>
      'ArchiveProgress(${phase.name}, $entryName, '
      '$overallBytes/$totalInputBytes, $filesDone/$filesTotal)';
}

/// zip 内的一个条目（[ArchiveEngine.list] 的返回项）。
class ArchiveEntry {
  const ArchiveEntry({
    required this.name,
    required this.size,
    required this.compressedSize,
    this.isDirectory = false,
  });

  final String name;
  final int size;
  final int compressedSize;
  final bool isDirectory;

  @override
  String toString() => 'ArchiveEntry($name, $size/$compressedSize)';
}

/// 一次压缩作业的请求。
class ZipRequest {
  const ZipRequest({
    required this.entries,
    required this.outputPath,
    this.level = CompressionLevel.normal,
    this.password,
    this.verifyAfterWrite = true,
  });

  /// 待写入的条目（顺序即写入顺序，调用方保证按根排序稳定）。
  final List<ZipEntryPlan> entries;

  /// 最终产物路径；写入期间使用 `<outputPath>.partial`，成功后原子重命名。
  final String outputPath;

  final CompressionLevel level;

  /// 运行时口令；仅内存持有，绝不落盘（§9.5）。
  final String? password;

  /// 写完后是否立即全量解码校验（CRC + MAC）。默认开启。
  final bool verifyAfterWrite;

  int get totalInputBytes => entries.fold(0, (sum, e) => sum + e.size);

  bool get isEncrypted => password != null && password!.isNotEmpty;
}
