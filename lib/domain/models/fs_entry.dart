class FsEntry {
  const FsEntry({
    required this.path,
    required this.isDirectory,
    this.size = 0,
    this.modified,
  });

  final String path;
  final bool isDirectory;
  final int size;
  final DateTime? modified;

  String get name => path.split('/').last;
}
