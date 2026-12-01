import 'fs_entry.dart';

class RemoteEntry extends FsEntry {
  const RemoteEntry({
    required super.path,
    required super.isDirectory,
    super.size,
    super.modified,
    this.etag,
    this.serverChecksums = const {},
  });

  final String? etag;
  final Map<String, String> serverChecksums;

  FsEntry toFsEntry() => FsEntry(
    path: path,
    isDirectory: isDirectory,
    size: size,
    modified: modified,
  );
}
