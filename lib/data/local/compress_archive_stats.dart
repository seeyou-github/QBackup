import 'dart:io';

import '../../core/logging/app_logger.dart';
import '../../domain/models/compress_config.dart';
import '../../domain/models/compress_task_snapshot.dart';
import '../../domain/models/task.dart';
import '../../domain/planning/compress_task_planner.dart';
import '../verify/hash.dart';

/// 读取压缩包保存文件夹里每个文件的实际状态。
///
/// 详情页与 CLI 场景共用这一份实现：两边判断「包被删了 / 被改了」的依据
/// 必须完全一致，否则会出现「界面说没变、脚本说变了」。
///
/// 不只看 `.zip`：根目录下的散文件是**不压缩直接复制**过来的，副本同样要
/// 参与比对（副本被删/被改也要同步一次），所以这里把所有文件都读一遍。
///
/// 校验值只在摘要档、且「大小与快照一致」时才读——大小已经不同就能判定
/// 被改，没必要再花一次 IO 把几百 MB 的包读一遍。「大小与修改时间」档完全
/// 不读内容，只用 [ArchiveStat.modified]。
Future<Map<String, ArchiveStat>> readArchiveStats({
  required CompressConfig config,
  required CompressTaskSnapshot? previous,
  required ChecksumPolicy checksum,
  CompressTaskPlanner planner = const CompressTaskPlanner(),
  Future<String> Function(String path, ChecksumPolicy policy)? hasher,
  String logScope = 'compress',
}) async {
  final dir = Directory(config.outputPath);
  final stats = <String, ArchiveStat>{};
  if (!await dir.exists()) return stats;
  await for (final entity in dir.list(followLinks: false)) {
    if (entity is! File) continue;
    final name = entity.uri.pathSegments.last;
    try {
      final stat = await entity.stat();
      stats[name] = ArchiveStat(size: stat.size, modified: stat.modified);
    } on Object catch (_) {
      continue;
    }
  }

  final candidates = {
    ...planner.archiveHashCandidates(
      config: config,
      checksum: checksum,
      previous: previous,
      archives: stats,
    ),
    ...planner.copyHashCandidates(
      checksum: checksum,
      previous: previous,
      copies: stats,
    ),
  };
  final hash = hasher ?? hashFile;
  for (final name in candidates) {
    try {
      final value = await hash('${config.outputPath}/$name', checksum);
      final stat = stats[name]!;
      stats[name] = ArchiveStat(
        size: stat.size,
        modified: stat.modified,
        checksum: value,
      );
    } on Object catch (error) {
      // 单个包读不出来不该让整页失败：留空会退化成「只比大小」。
      AppLogger.instance.warn(logScope, 'archive.hashFailed', {
        'name': name,
        'message': '$error',
      });
    }
  }
  return stats;
}
