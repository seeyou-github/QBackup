import 'dart:io';

import '../../core/logging/app_logger.dart';
import '../../domain/models/compress_config.dart';
import '../../domain/models/compress_task_snapshot.dart';
import '../../domain/models/task.dart';
import '../../domain/planning/compress_task_planner.dart';
import '../verify/hash.dart';

/// 读取压缩包保存文件夹里每个 `.zip` 的实际状态。
///
/// 详情页与 CLI 场景共用这一份实现：两边判断「包被删了 / 被改了」的依据
/// 必须完全一致，否则会出现「界面说没变、脚本说变了」。
///
/// 校验值只在「大小与快照一致」时才读——大小已经不同就能判定被改，
/// 没必要再花一次 IO 把几百 MB 的包读一遍。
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
    if (!name.toLowerCase().endsWith('.zip')) continue;
    try {
      stats[name] = ArchiveStat(size: await entity.length());
    } on Object catch (_) {
      continue;
    }
  }

  final candidates = planner.archiveHashCandidates(
    config: config,
    previous: previous,
    archives: stats,
  );
  final hash = hasher ?? hashFile;
  for (final name in candidates) {
    try {
      final value = await hash('${config.outputPath}/$name', checksum);
      final stat = stats[name]!;
      stats[name] = ArchiveStat(size: stat.size, checksum: value);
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
