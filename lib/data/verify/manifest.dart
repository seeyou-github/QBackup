import 'dart:convert';
import 'dart:io';

/// 单个文件的清单条目（设计文档 §6.6）：size/mtime 必填，哈希按策略可选。
class ManifestFile {
  const ManifestFile({required this.size, this.mtime, this.sha256, this.md5});

  final int size;
  final String? mtime;
  final String? sha256;
  final String? md5;

  Map<String, Object?> toJson() => {
    'size': size,
    if (mtime != null) 'mtime': mtime,
    if (sha256 != null) 'sha256': sha256,
    if (md5 != null) 'md5': md5,
  };

  factory ManifestFile.fromJson(Map<String, Object?> json) => ManifestFile(
    size: (json['size'] as num?)?.toInt() ?? 0,
    mtime: json['mtime'] as String?,
    sha256: json['sha256'] as String?,
    md5: json['md5'] as String?,
  );
}

/// 远端哈希清单：`<taskId>.manifest.json.gz`。
class VerifyManifest {
  const VerifyManifest({
    required this.taskId,
    required this.generatedAt,
    this.version = 1,
    this.files = const {},
  });

  static const directory = '.qbackup/manifest';

  final int version;
  final String taskId;
  final DateTime generatedAt;

  /// 相对路径（`/` 分隔）→ 条目。
  final Map<String, ManifestFile> files;

  static String fileNameFor(String taskId) => '$taskId.manifest.json.gz';

  static String pathFor(String taskId) => '$directory/${fileNameFor(taskId)}';

  Map<String, Object?> toJson() => {
    'version': version,
    'taskId': taskId,
    'generatedAt': generatedAt.toUtc().toIso8601String(),
    'files': {
      for (final entry in files.entries) entry.key: entry.value.toJson(),
    },
  };

  factory VerifyManifest.fromJson(Map<String, Object?> json) => VerifyManifest(
    version: (json['version'] as num?)?.toInt() ?? 1,
    taskId: json['taskId'] as String? ?? '',
    generatedAt:
        DateTime.tryParse(json['generatedAt'] as String? ?? '')?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    files: {
      for (final entry
          in (json['files'] as Map<String, Object?>? ?? const {}).entries)
        entry.key: ManifestFile.fromJson(
          (entry.value as Map?)?.cast<String, Object?>() ?? const {},
        ),
    },
  );

  List<int> encode() => GZipCodec().encode(utf8.encode(jsonEncode(toJson())));

  static VerifyManifest decode(List<int> bytes) => VerifyManifest.fromJson(
    (jsonDecode(utf8.decode(GZipCodec().decode(bytes))) as Map)
        .cast<String, Object?>(),
  );
}
