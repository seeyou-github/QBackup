/// 远端设备的存储容量：总容量与已用字节。
///
/// 只有能确认拿到正确容量数据的后端才会产出它（目前是 TeraCloud 的专用
/// 容量接口）；拿不到时调用方返回 null，界面整块隐藏。
class RemoteStorageQuota {
  const RemoteStorageQuota({required this.totalBytes, required this.usedBytes});

  /// 总容量（字节）。
  final int totalBytes;

  /// 已使用（字节）。
  final int usedBytes;

  /// 剩余空间（字节），已用超过总量时按 0 计。
  int get freeBytes => totalBytes > usedBytes ? totalBytes - usedBytes : 0;

  /// 使用率（0~100）；总量无效时按 0。
  double get usedPercent => totalBytes <= 0
      ? 0
      : (usedBytes / totalBytes * 100).clamp(0, 100).toDouble();
}
