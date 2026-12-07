import 'fs_entry.dart';

/// 压缩任务快照里的一个源文件。
///
/// 判断「同一个文件有没有被改过」靠三件套：大小 → 修改时间 → 校验值。
/// 大小不同直接算修改；大小相同且时间（秒级）没变视为没动；时间变了才回去
/// 比校验值。选「文件大小与修改时间」这一档时 [checksum] 为空，时间变了
/// 就直接算修改。
class SnapshotFile {
  const SnapshotFile({required this.size, this.modified, this.checksum = ''});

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
    this.modified,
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

  /// 压缩包本身的修改时间。「大小与修改时间」这一档靠它判断包有没有被
  /// 重新生成/覆盖；摘要档不看它（重新压缩必然会改时间）。
  final DateTime? modified;

  Map<String, Object?> toJson() => {
    'root': rootRelPath,
    'size': size,
    'checksum': checksum,
    if (modified != null) 'modified': modified!.toUtc().toIso8601String(),
    'hot': hot,
    'encrypted': encrypted,
  };

  factory SnapshotArchive.fromJson(String name, Map<String, Object?> json) =>
      SnapshotArchive(
        name: name,
        rootRelPath: json['root'] as String? ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
        checksum: json['checksum'] as String? ?? '',
        modified: _dateOf(json['modified']),
        hot: json['hot'] as bool? ?? false,
        encrypted: json['encrypted'] as bool? ?? false,
      );
}

/// 压缩任务的比对基准（每个任务一份，落盘为 `<taskId>.ctask.json`）。
///
/// 三部分正好对应「压缩任务详情」的三类行：
/// - [files]：需要压缩的文件夹里**全部**参与压缩的文件（含校验值），
///   以及根目录下散文件的源文件记录（键就是它的一级相对路径，如 `a.txt`）；
/// - [archives]：压缩包保存文件夹里**全部**由本任务产出的压缩包；
/// - [copies]：根目录散文件同步到保存文件夹后的同名副本（不压缩，直接复制）。
///
/// 前两部分齐了才能回答「源文件夹动了没」「压缩包还在不在、有没有被人改过」；
/// [copies] 则用来回答「副本还在不在、有没有被人动过」。
class CompressTaskSnapshot {
  const CompressTaskSnapshot({
    this.files = const {},
    this.archives = const {},
    this.copies = const {},
    this.checksumPolicy = 'size',
  });

  final Map<String, SnapshotFile> files;
  final Map<String, SnapshotArchive> archives;

  /// 散文件副本：键是副本文件名（与源目录里的一级相对路径一致）。
  final Map<String, SnapshotFile> copies;

  /// 生成 [files] 里校验值用的算法名。
  ///
  /// 换算法（md5 → sha256）后旧摘要与新摘要必然不等，不能直接比较；比对前
  /// 先看这里是否与当前任务一致，不一致就按「基准需重建」处理。
  final String checksumPolicy;

  static const empty = CompressTaskSnapshot();

  bool get isEmpty => files.isEmpty && archives.isEmpty && copies.isEmpty;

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
    Map<String, SnapshotFile>? copies,
    String? checksumPolicy,
  }) => CompressTaskSnapshot(
    files: files ?? this.files,
    archives: archives ?? this.archives,
    copies: copies ?? this.copies,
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
    'copies': {
      for (final entry in copies.entries) entry.key: entry.value.toJson(),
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
    final copies = <String, SnapshotFile>{};
    final rawCopies = json['copies'];
    if (rawCopies is Map) {
      for (final entry in rawCopies.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        copies[entry.key.toString()] = SnapshotFile.fromJson(
          value.cast<String, Object?>(),
        );
      }
    }
    return CompressTaskSnapshot(
      files: files,
      archives: archives,
      copies: copies,
      checksumPolicy: json['checksumPolicy'] as String? ?? 'size',
    );
  }
}

DateTime? _dateOf(Object? value) {
  if (value is! String) return null;
  return DateTime.tryParse(value);
}
