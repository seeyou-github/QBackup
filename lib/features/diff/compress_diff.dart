import '../../domain/planning/compress_planner.dart';

/// 差异视图中的一行文件变化。
class CompressDiffRow {
  const CompressDiffRow({
    required this.path,
    required this.status,
    required this.size,
  });

  final String path;
  final CompressFileStatus status;

  /// 字节数；删除项在本地已不存在，取上次清单里的大小。
  final int size;

  String get name {
    final index = path.lastIndexOf('/');
    return index < 0 ? path : path.substring(index + 1);
  }
}

/// 差异视图中的一个产物（一个 zip）。
class CompressDiffArtifact {
  const CompressDiffArtifact({
    required this.name,
    required this.rootRelPath,
    required this.kind,
    required this.encrypted,
    required this.fileCount,
    required this.totalBytes,
    required this.changes,
    this.reason,
  });

  final String name;
  final String rootRelPath;
  final CompressArtifactKind kind;
  final bool encrypted;

  /// 该产物包含的文件总数（不只变化项）。
  final int fileCount;

  /// 该产物输入总字节数。
  final int totalBytes;

  /// 相对上次运行的差异行，按路径排序。
  final List<CompressDiffRow> changes;

  /// 需要重建的原因；内容未变的产物为 null。
  final RebuildReason? reason;

  bool get rebuild => reason != null;

  bool get isHighFrequency => kind == CompressArtifactKind.hot;

  bool get hasChanges => changes.isNotEmpty;

  int get addedCount => _count(CompressFileStatus.added);

  int get modifiedCount => _count(CompressFileStatus.modified);

  int get deletedCount => _count(CompressFileStatus.deleted);

  int _count(CompressFileStatus status) =>
      changes.where((row) => row.status == status).length;
}

/// 压缩模式的差异汇总：把计划器结果按产物重新组织，界面直接消费。
///
/// 计划器输出的是「产物列表 + 扁平变化列表 + 文件→产物映射」，
/// 差异页需要的是「每个产物下挂了哪些变化、为什么重建、哪些不用动、
/// 哪些历史产物要清理」，这一层只做重组，不重新判定任何东西。
class CompressDiff {
  const CompressDiff({
    required this.artifacts,
    required this.upToDate,
    required this.stale,
    required this.roots,
    required this.orphanChanges,
    this.excludedFiles = 0,
  });

  /// 需要重建并上传的产物。
  final List<CompressDiffArtifact> artifacts;

  /// 内容未变、可直接跳过的产物。
  final List<CompressDiffArtifact> upToDate;

  /// 上次产出、本次不再产出的产物名（同步模式清理，复制模式保留）。
  final List<String> stale;

  final List<CompressRootPlan> roots;

  /// 找不到归属产物的变化：删掉的根、改名后的旧产物下的文件。
  /// 键为产物名（可能为空串），值为该产物下的差异行。
  final Map<String, List<CompressDiffRow>> orphanChanges;

  final int excludedFiles;

  factory CompressDiff.fromPlan(CompressPlan plan, {int excludedFiles = 0}) {
    final changesByName = <String, List<CompressFileChange>>{};
    for (final change in plan.changes) {
      changesByName
          .putIfAbsent(change.artifactName, () => <CompressFileChange>[])
          .add(change);
    }

    CompressDiffArtifact convert(CompressArtifactPlan artifact) {
      final sizes = <String, int>{
        for (final entry in artifact.entries) entry.entryName: entry.size,
      };
      final changes = [
        for (final change in changesByName[artifact.artifactName] ?? const [])
          CompressDiffRow(
            path: change.path,
            status: change.status,
            size: sizes[change.path] ?? 0,
          ),
      ]..sort((a, b) => a.path.compareTo(b.path));
      return CompressDiffArtifact(
        name: artifact.artifactName,
        rootRelPath: artifact.rootRelPath,
        kind: artifact.kind,
        encrypted: artifact.encrypted,
        fileCount: artifact.entries.length,
        totalBytes: artifact.totalBytes,
        changes: changes,
        reason: artifact.reason,
      );
    }

    final producedNames = {
      for (final artifact in [...plan.artifacts, ...plan.upToDate])
        artifact.artifactName,
    };

    final artifacts = plan.artifacts.map(convert).toList()
      ..sort(_compareArtifact);
    final upToDate = plan.upToDate.map(convert).toList()
      ..sort(_compareArtifact);

    final orphans = <String, List<CompressDiffRow>>{};
    for (final entry in changesByName.entries) {
      if (producedNames.contains(entry.key)) continue;
      orphans[entry.key] = [
        for (final change in entry.value)
          CompressDiffRow(path: change.path, status: change.status, size: 0),
      ]..sort((a, b) => a.path.compareTo(b.path));
    }

    return CompressDiff(
      artifacts: artifacts,
      upToDate: upToDate,
      stale: plan.staleArtifacts,
      roots: plan.roots,
      orphanChanges: Map.unmodifiable(orphans),
      excludedFiles: excludedFiles,
    );
  }

  bool get hasWork => artifacts.isNotEmpty || stale.isNotEmpty;

  bool get isUpToDate => !hasWork;

  /// 首次运行：没有任何历史产物，全部产物都是首次构建。
  bool get firstRun =>
      artifacts.isNotEmpty &&
      upToDate.isEmpty &&
      artifacts.every((a) => a.reason == RebuildReason.firstRun);

  int get addedCount => artifacts.fold(0, (sum, a) => sum + a.addedCount);

  int get modifiedCount => artifacts.fold(0, (sum, a) => sum + a.modifiedCount);

  /// 删除项包含两部分：仍产出产物里消失的文件，以及整体不再产出的旧产物
  /// （删掉的根、改名后的旧产物）下的文件。
  int get deletedCount =>
      artifacts.fold(0, (sum, a) => sum + a.deletedCount) +
      orphanChanges.values.fold(
        0,
        (sum, rows) =>
            sum +
            rows
                .where((row) => row.status == CompressFileStatus.deleted)
                .length,
      );

  int get changedFileCount => addedCount + modifiedCount + deletedCount;

  int get totalInputBytes => artifacts.fold(0, (sum, a) => sum + a.totalBytes);

  int get totalFiles => artifacts.fold(0, (sum, a) => sum + a.fileCount);

  /// 未选中的根数量（不压缩、不传输，仅清理其历史产物）。
  int get skippedRoots => roots.where((root) => !root.selected).length;

  static int _compareArtifact(CompressDiffArtifact a, CompressDiffArtifact b) {
    final byRoot = a.rootRelPath.compareTo(b.rootRelPath);
    if (byRoot != 0) return byRoot;
    return a.kind.index.compareTo(b.kind.index);
  }
}
