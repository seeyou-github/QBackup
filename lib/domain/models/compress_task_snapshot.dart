import 'fs_entry.dart';

/// 压缩任务快照里的一个源文件。
///
/// 判断「同一个文件有没有被改过」靠三件套：大小 → 修改时间 → 校验值。
/// 大小不同直接算修改；大小相同且时间也在容差内视为没动；时间变了才回去
/// 比校验值。所以 [checksum] 必须是按任务「校验方式」算出来的摘要。
class SnapshotFile {
  const SnapshotFile({
    required this.size,
    this.modified,
    this.checksum = '',
  });

  final int size;
  final DateTime? modified;
  final String checksum;

  SnapshotFile copyWith({int? size, DateTime? modified, String? checksum}) =>
      SnapshotFile(
        size: size ?? this.size,
        modified: modified ?? this.modified,
        checksum: checksum ?? this.checksum,
      );

  factory SnapshotFile.fromEntry(FsEntry entry, {String checksum = ''}) =>
      SnapshotFile(
        size: entry.size,
        modified: entry.modified,
        checksum: checksum,
      );

  Map<String, Object?> toJson() => {
    'size': size,
    if (modified != null) 'modified': modified!.toUtc().toIso8601String(),
    if (checksum.isNotEmpty) 'checksum': checksum,
  };

  factory SnapshotFile.fromJson(Map<String, Object?> json) => SnapshotFile(
    size: (json['size'] as num?)?.toInt() ?? 0,
    modified: _dateOf(json['modified']),
    checksum: json['checksum'] as String? ?? '',
  );
}

/// 快照里的一个压缩包（产物）。
class SnapshotArchive {
  const SnapshotArchive({
    required this.name,
    required this.rootRelPath,
    required this.size,
    required this.checksum,
    this.hot = false,
    this.encrypted = false,
  });

  final String name;

  /// 该压缩包由哪个一级子文件夹产出。
  final String rootRelPath;

  final int size;
  final String checksum;
  final bool hot;
  final bool encrypted;

  Map<String, Object?> toJson() => {
    'root': rootRelPath,
    'size': size,
    'checksum': checksum,
    'hot': hot,
    'encrypted': encrypted,
  };

  factory SnapshotArchive.fromJson(String name, Map<String, Object?> json) =>
      SnapshotArchive(
        name: name,
        rootRelPath: json['root'] as String? ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
        checksum: json['checksum'] as String? ?? '',
        hot: json['hot'] as bool? ?? false,
        encrypted: json['encrypted'] as bool? ?? false,
      );
}

/// 压缩任务的比对基准（每个任务一份，落盘为 `<taskId>.ctask.json`）。
///
/// 两部分正好对应「压缩任务详情」的两列：
/// - [files]：需要压缩的文件夹里**全部**参与压缩的文件（含校验值）；
/// - [archives]：压缩包保存文件夹里**全部**由本任务产出的压缩包。
///
/// 只有这两份都齐了，才能在不重新压缩的前提下回答「源文件夹动了没」
/// 「压缩包还在不在、有没有被人改过」。
class CompressTaskSnapshot {
  const CompressTaskSnapshot({
    this.files = const {},
    this.archives = const {},
    this.checksumPolicy = 'md5',
  });

  final Map<String, SnapshotFile> files;
  final Map<String, SnapshotArchive> archives;

  /// 生成 [files] 里校验值用的算法名，仅用于诊断与换算法后的降级判断。
  final String checksumPolicy;

  static const empty = CompressTaskSnapshot();

  bool get isEmpty => files.isEmpty && archives.isEmpty;

  /// 某个一级子文件夹下的文件。
  Map<String, SnapshotFile> filesOf(String rootRelPath) {
    final prefix = rootRelPath.isEmpty ? '' : '$rootRelPath/';
    return {
      for (final entry in files.entries)
        if (prefix.isEmpty || entry.key.startsWith(prefix))
          entry.key: entry.value,
    };
  }

  Iterable<SnapshotArchive> archivesOf(String rootRelPath) =>
      archives.values.where((archive) => archive.rootRelPath == rootRelPath);

  CompressTaskSnapshot copyWith({
    Map<String, SnapshotFile>? files,
    Map<String, SnapshotArchive>? archives,
    String? checksumPolicy,
  }) => CompressTaskSnapshot(
    files: files ?? this.files,
    archives: archives ?? this.archives,
    checksumPolicy: checksumPolicy ?? this.checksumPolicy,
  );

  Map<String, Object?> toJson() => {
    'schemaVersion': 1,
    'checksumPolicy': checksumPolicy,
    'files': {
      for (final entry in files.entries) entry.key: entry.value.toJson(),
    },
    'archives': {
      for (final entry in archives.entries) entry.key: entry.value.toJson(),
    },
  };

  factory CompressTaskSnapshot.fromJson(Map<String, Object?> json) {
    final files = <String, SnapshotFile>{};
    final rawFiles = json['files'];
    if (rawFiles is Map) {
      for (final entry in rawFiles.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        files[entry.key.toString()] = SnapshotFile.fromJson(
          value.cast<String, Object?>(),
        );
      }
    }
    final archives = <String, SnapshotArchive>{};
    final rawArchives = json['archives'];
    if (rawArchives is Map) {
      for (final entry in rawArchives.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        archives[entry.key.toString()] = SnapshotArchive.fromJson(
          entry.key.toString(),
          value.cast<String, Object?>(),
        );
      }
    }
    return CompressTaskSnapshot(
      files: files,
      archives: archives,
      checksumPolicy: json['checksumPolicy'] as String? ?? 'md5',
    );
  }
}

DateTime? _dateOf(Object? value) {
  if (value is! String) return null;
  return DateTime.tryParse(value);
}
