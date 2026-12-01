class WebDavPath {
  const WebDavPath._();

  static List<String> split(String path) =>
      path.split('/').where((segment) => segment.isNotEmpty).toList();

  static String normalize(String path) => split(path).join('/');

  static String stripBasePath(String hrefPath, String basePath) {
    final base = basePath.endsWith('/') ? basePath : '$basePath/';
    final baseWithoutSlash = base.endsWith('/')
        ? base.substring(0, base.length - 1)
        : base;
    final String relative;
    if (hrefPath == base || hrefPath == baseWithoutSlash) {
      relative = '';
    } else if (hrefPath.startsWith(base)) {
      relative = hrefPath.substring(base.length);
    } else if (hrefPath.startsWith(basePath)) {
      relative = hrefPath.substring(basePath.length);
    } else {
      relative = hrefPath;
    }
    return relative.replaceAll(RegExp(r'^/+|/+$'), '');
  }

  static String dirname(String path) {
    final normalized = normalize(path);
    final index = normalized.lastIndexOf('/');
    return index <= 0 ? '' : normalized.substring(0, index);
  }

  static String basename(String path) {
    final normalized = normalize(path);
    final index = normalized.lastIndexOf('/');
    return index < 0 ? normalized : normalized.substring(index + 1);
  }
}
