import 'dart:convert';
import 'dart:io';

import '../../domain/models/fs_entry.dart';
import '../../domain/models/task.dart';

/// 单个文件的清单条目（设计文档 §6.6）：size/mtime 必填，哈希按策略可选。
class ManifestFile {
  const ManifestFile({
    required this.size,
    this.mtime,
    this.sha256,
    this.sha1,
    this.md5,
  });

  final int size;
  final String? mtime;
  final String? sha256;
  final String? sha1;
  final String? md5;

  /// 该条目是否带有指定策略的哈希（`size` 恒为 true）。
  bool hasHash(ChecksumPolicy policy) => switch (policy) {
    ChecksumPolicy.size => true,
    ChecksumPolicy.md5 => (md5 ?? '').isNotEmpty,
    ChecksumPolicy.sha1 => (sha1 ?? '').isNotEmpty,
    ChecksumPolicy.sha256 => (sha256 ?? '').isNotEmpty,
  };

  String? hashFor(ChecksumPolicy policy) => switch (policy) {
    ChecksumPolicy.size => null,
    ChecksumPolicy.md5 => md5,
    ChecksumPolicy.sha1 => sha1,
    ChecksumPolicy.sha256 => sha256,
  };

  Map<String, Object?> toJson() => {
    'size': size,
    if (mtime != null) 'mtime': mtime,
    if (sha256 != null) 'sha256': sha256,
    if (sha1 != null) 'sha1': sha1,
    if (md5 != null) 'md5': md5,
  };

  factory ManifestFile.fromJson(Map<String, Object?> json) => ManifestFile(
    size: (json['size'] as num?)?.toInt() ?? 0,
    mtime: json['mtime'] as String?,
    sha256: json['sha256'] as String?,
    sha1: json['sha1'] as String?,
    md5: json['md5'] as String?,
  );
}

/// 清单条目 → 增量判断基准（相对路径 → 上次传输时记下的 size/mtime）。
///
/// 差异预览与实际运行必须用同一份基准，否则会出现「预览说要传、执行却
/// 全部跳过」这种自相矛盾。没有清单（首次运行、清单被删、换了设备）时
/// 返回空表，由 [DiffPlanner] 退回比较目标端条目。
Map<String, FsEntry> manifestBaseline(VerifyManifest? manifest) {
  final files = manifest?.files;
  if (files == null || files.isEmpty) return const {};
  return {
    for (final entry in files.entries)
      entry.key: FsEntry(
        path: entry.key,
        isDirectory: false,
        size: entry.value.size,
        modified: DateTime.tryParse(entry.value.mtime ?? ''),
      ),
  };
}

/// 远端哈希清单：`<taskId>.manifest.json.gz`。
///
/// v2 相比 v1 增加 `policy` 与 `deviceId`：前者说明条目里的哈希按哪档策略
/// 生成，后者仅用于诊断「这份清单是哪台设备写的」。两者都不参与路径或
/// 权限决策。v1 清单仍可读入（按 `policy=size` 处理）。
class VerifyManifest {
  const VerifyManifest({
    required this.taskId,
    required this.generatedAt,
    this.version = currentVersion,
    this.policy = ChecksumPolicy.size,
    this.deviceId = '',
    this.files = const {},
  });

  /// 当前写出的清单版本。
  static const currentVersion = 2;

  static const directory = '.qbackup/manifest';

  final int version;
  final String taskId;
  final DateTime generatedAt;

  /// 生成条目时使用的校验策略。
  final ChecksumPolicy policy;

  /// 写入该清单的设备标识（仅用于诊断）。
  final String deviceId;

  /// 相对路径（`/` 分隔）→ 条目。
  final Map<String, ManifestFile> files;

  bool get isLegacy => version < currentVersion;

  static String fileNameFor(String taskId) => '$taskId.manifest.json.gz';

  static String pathFor(String taskId) => '$directory/${fileNameFor(taskId)}';

  /// 合并式更新：保留上次清单里仍然存在的条目，用本次结果覆盖，
  /// 删掉已不存在的路径。「只传了 1 个文件」的运行不会把其余条目清空。
  VerifyManifest merged({
    required Map<String, ManifestFile> updates,
    Set<String> removed = const {},
    required ChecksumPolicy policy,
    required String deviceId,
    required DateTime generatedAt,
  }) {
    final next = <String, ManifestFile>{
      for (final entry in files.entries)
        if (!removed.contains(entry.key) && !updates.containsKey(entry.key))
          entry.key: entry.value,
      ...updates,
    };
    return VerifyManifest(
      taskId: taskId,
      generatedAt: generatedAt,
      policy: policy,
      deviceId: deviceId,
      files: next,
    );
  }

  /// 跨设备复用：路径与大小一致、且带有所需策略的哈希时才可信。
  ManifestFile? reusable(
    String path, {
    required int size,
    ChecksumPolicy? policy,
  }) {
    final entry = files[path];
    if (entry == null || entry.size != size) return null;
    final wanted = policy ?? this.policy;
    if (wanted == ChecksumPolicy.size) return null;
    return entry.hasHash(wanted) ? entry : null;
  }

  Map<String, Object?> toJson() => {
    'version': version,
    'taskId': taskId,
    'generatedAt': generatedAt.toUtc().toIso8601String(),
    'policy': policy.name,
    'deviceId': deviceId,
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
    policy: _policyByName(json['policy'] as String?),
    deviceId: json['deviceId'] as String? ?? '',
    files: {
      for (final entry
          in (json['files'] as Map<String, Object?>? ?? const {}).entries)
        entry.key: ManifestFile.fromJson(
          (entry.value as Map?)?.cast<String, Object?>() ?? const {},
        ),
    },
  );

  List<int> encode() => GZipCodec().encode(utf8.encode(jsonEncode(toJson())));

  /// 解码失败（gzip 损坏 / JSON 非法 / 顶层不是对象）抛 [FormatException]，
  /// 由调用方降级为「无清单」并整份重写，绝不静默当成空清单去覆盖远端。
  static VerifyManifest decode(List<int> bytes) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(GZipCodec().decode(bytes)));
    } on Object catch (error) {
      throw FormatException('manifest.decode: ${error.runtimeType}');
    }
    if (decoded is! Map) {
      throw const FormatException('manifest.decode: payload is not an object');
    }
    return VerifyManifest.fromJson(decoded.cast<String, Object?>());
  }

  static ChecksumPolicy _policyByName(String? name) {
    for (final policy in ChecksumPolicy.values) {
      if (policy.name == name) return policy;
    }
    return ChecksumPolicy.size;
  }
}
