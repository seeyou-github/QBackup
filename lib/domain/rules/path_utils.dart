class PathUtils {
  const PathUtils._();

  /// 统一为正斜杠、去除首尾分隔符、空段与 `.` 段；保留 `..` 以便上层校验。
  static String normalize(String path) {
    final raw = path.trim().replaceAll('\\', '/');
    return raw
        .split('/')
        .where((segment) => segment.isNotEmpty && segment != '.')
        .join('/');
  }

  static List<String> segments(String path) =>
      normalize(path)
          .split('/')
          .where((segment) => segment.isNotEmpty)
          .toList();

  static String join(String parent, String child) {
    final left = normalize(parent);
    final right = normalize(child);
    if (left.isEmpty) return right;
    if (right.isEmpty) return left;
    return '$left/$right';
  }

  static String lower(String path) => normalize(path).toLowerCase();

  static bool samePath(String a, String b) => lower(a) == lower(b);

  /// child 是否位于 parent 之下（不含相等）。
  static bool isWithin(String child, String parent) {
    final childPath = lower(child);
    final parentPath = lower(parent);
    if (parentPath.isEmpty) return childPath.isNotEmpty;
    return childPath.startsWith('$parentPath/');
  }

  /// 校验远端/根内相对路径；返回错误码，合法时返回 null。
  static String? validateRelative(String path) {
    final raw = path.trim();
    if (raw.isEmpty) return 'path.empty';
    if (RegExp(r'^[A-Za-z]:').hasMatch(raw) ||
        raw.startsWith('\\') ||
        raw.startsWith('/')) {
      return 'path.absolute';
    }
    final normalized = normalize(raw);
    if (normalized.isEmpty) return 'path.empty';
    if (segments(normalized).contains('..')) return 'path.traversal';
    return null;
  }

  /// 校验绝对路径（「本地设备」的目标目录）；返回错误码，合法时返回 null。
  ///
  /// 本地设备的目标是本机文件夹，必须是绝对路径：`D:/Backup`、`/storage/...`、
  /// UNC 的 `//server/share`。相对路径交给 [validateRelative] 用在远端设备上。
  static String? validateAbsolute(String path) {
    final raw = path.trim();
    if (raw.isEmpty) return 'path.empty';
    final unified = raw.replaceAll('\\', '/');
    if (RegExp(r'^[A-Za-z]:/').hasMatch(unified)) return null;
    if (unified.startsWith('/')) return null;
    return 'path.relative';
  }
}
