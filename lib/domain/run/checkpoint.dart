/// 运行检查点（设计文档 §5.5）：阶段、已完成文件集合与失败摘要。
///
/// 持久化于 `runs.checkpoint_json`；用于应用被杀后继续/放弃。
class RunCheckpoint {
  RunCheckpoint({Set<String>? completedPaths, Map<String, String>? failedPaths})
    : completedPaths = completedPaths ?? <String>{},
      failedPaths = failedPaths ?? <String, String>{};

  /// 已完成且无需重做的相对路径。
  final Set<String> completedPaths;

  /// 相对路径 → 错误码。
  final Map<String, String> failedPaths;

  void complete(String path) {
    completedPaths.add(path);
    failedPaths.remove(path);
  }

  void fail(String path, String? code) {
    failedPaths[path] = code ?? 'run.failed';
  }

  factory RunCheckpoint.fromJson(Map<String, dynamic> json) {
    final completed = json['completed'];
    final failed = json['failed'];
    return RunCheckpoint(
      completedPaths: completed is List
          ? {for (final path in completed) path.toString()}
          : {},
      failedPaths: failed is Map
          ? {
              for (final entry in failed.entries)
                entry.key.toString(): entry.value.toString(),
            }
          : {},
    );
  }

  Map<String, dynamic> toJson() => {
    'completed': completedPaths.toList()..sort(),
    'failed': failedPaths,
  };
}
