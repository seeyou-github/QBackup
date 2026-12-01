class LogRotationPolicy {
  const LogRotationPolicy({this.maxBytes = 5 * 1024 * 1024, this.maxFiles = 5});

  final int maxBytes;
  final int maxFiles;

  bool shouldRotate(int currentBytes) => currentBytes >= maxBytes;
}
