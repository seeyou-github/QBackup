/// 窗口还原尺寸（物理像素）。
///
/// Windows runner 在缩放 / 关闭结束时把 `GetWindowPlacement().rcNormalPosition`
/// 写进 `settings.json` 的顶层 `window` 段；最大化时记录的仍是还原后的尺寸，
/// 所以「全屏除外」。备份包用同一个结构把它带到另一台机器。
class WindowSize {
  const WindowSize({required this.width, required this.height});

  /// 与 `windows/runner/utils.cpp` 使用同一套合理区间：太小或大得离谱
  /// （换了显示器 / 分辨率）就当没有记录。
  static const minWidth = 320;
  static const minHeight = 240;
  static const maxWidth = 20000;
  static const maxHeight = 20000;

  final int width;
  final int height;

  bool get isValid =>
      width >= minWidth &&
      width <= maxWidth &&
      height >= minHeight &&
      height <= maxHeight;

  Map<String, Object?> toJson() => {'width': width, 'height': height};

  /// 读不出两个合法正整数时返回 null（旧配置、手工改坏都按「没记录」处理）。
  static WindowSize? fromJson(Object? json) {
    if (json is! Map) return null;
    final width = json['width'];
    final height = json['height'];
    if (width is! num || height is! num) return null;
    final size = WindowSize(width: width.toInt(), height: height.toInt());
    return size.isValid ? size : null;
  }

  @override
  bool operator ==(Object other) =>
      other is WindowSize && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => 'WindowSize(${width}x$height)';
}
