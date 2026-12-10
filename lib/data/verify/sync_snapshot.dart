import 'dart:convert';
import 'dart:io';

/// 单个文件在同步快照里的记录。
///
/// 只有 `size` / `mtime` / `md5` 三项，**刻意不带 taskId、deviceId、绝对路径**：
/// 快照要能跟着远端目录走，换了电脑、换了本地路径、重命名了源目录都能继续用。
/// `md5` 缺失的条目视为不可信（历史清单、外部工具写的），按「无快照记录」处理。
class SyncEntry {
  const SyncEntry({required this.size, this.mtime, this.md5});

  final int size;

  /// UTC ISO-8601 文本；解析不出来时 [modified] 返回 null。
  final String? mtime;

  /// 上次确认过的内容摘要（小写十六进制）。空表示没有内容基准。
  final String? md5;

  bool get hasDigest => (md5 ?? '').isNotEmpty;

  DateTime? get modified => DateTime.tryParse(mtime ?? '');

  Map<String, Object?> toJson() => {
    'size': size,
    if (mtime != null) 'mtime': mtime,
    if (md5 != null) 'md5': md5,
  };

  factory SyncEntry.fromJson(Map<String, Object?> json) => SyncEntry(
    size: (json['size'] as num?)?.toInt() ?? 0,
    mtime: json['mtime'] as String?,
    md5: json['md5'] as String?,
  );

  @override
  String toString() => 'SyncEntry(size: $size, mtime: $mtime, md5: $md5)';
}

/// 远端同步目录的内容快照：`<远端目录>/.qbackup/sync.snapshot.json.gz`。
///
/// 定位规则是「一个远端目录一份快照」，与任务无关。因此：
/// - 新建任务、换电脑、换本地路径，只要远端目录相同就能复用同一份快照；
/// - 同一远端目录**只能有一个同步任务**（两个写者会互相覆盖，增量永久失效）；
/// - 删除任务**不得**删除这份快照，否则「删任务再新建」的场景立刻退化。
///
/// v3 相比 v2（`.qbackup/manifest/<taskId>.manifest.json.gz`）：
/// 去掉 `taskId` 与 `deviceId`，`md5` 是唯一的内容摘要字段，不再兼容 v1/v2。
/// 旧清单既不读取也不删除。
class SyncSnapshot {
  const SyncSnapshot({
    required this.generatedAt,
    this.version = currentVersion,
    this.files = const {},
  });

  /// 当前写出的快照版本。
  static const currentVersion = 3;

  static const kind = 'sync';

  /// 应用自己的元数据目录（顶层）。扫描器会整目录保留，永不当成用户数据。
  static const directory = '.qbackup';

  static const fileName = 'sync.snapshot.json.gz';

  /// 相对远端同步目录的路径。
  static const relativePath = '$directory/$fileName';

  final int version;
  final DateTime generatedAt;

  /// 相对路径（`/` 分隔）→ 条目。
  final Map<String, SyncEntry> files;

  bool get isEmpty => files.isEmpty;

  int get length => files.length;

  SyncEntry? entryOf(String path) => files[path];

  /// 合并式更新：保留上次快照里仍然存在的条目，用本次结果覆盖，
  /// 删掉已不存在的路径，并允许只刷新 mtime（3.3 判定「内容未变」时）。
  ///
  /// `mtimeRefreshes` 与 `updates` 互斥：同一路径出现在 `updates` 里时以它为准。
  /// 快照里没有的路径不会被「凭空刷新」出来——没有内容基准的条目没有意义。
  SyncSnapshot merged({
    Map<String, SyncEntry> updates = const {},
    Map<String, String> mtimeRefreshes = const {},
    Set<String> removed = const {},
    required DateTime generatedAt,
  }) {
    final next = <String, SyncEntry>{
      for (final entry in files.entries)
        if (!removed.contains(entry.key) && !updates.containsKey(entry.key))
          entry.key: entry.value,
      ...updates,
    };
    for (final refresh in mtimeRefreshes.entries) {
      if (removed.contains(refresh.key) || updates.containsKey(refresh.key)) {
        continue;
      }
      final previous = next[refresh.key];
      if (previous == null) continue;
      next[refresh.key] = SyncEntry(
        size: previous.size,
        mtime: refresh.value,
        md5: previous.md5,
      );
    }
    return SyncSnapshot(generatedAt: generatedAt, files: next);
  }

  Map<String, Object?> toJson() => {
    'version': version,
    'kind': kind,
    'generatedAt': generatedAt.toUtc().toIso8601String(),
    'files': {
      for (final entry in files.entries) entry.key: entry.value.toJson(),
    },
  };

  factory SyncSnapshot.fromJson(Map<String, Object?> json) => SyncSnapshot(
    version: (json['version'] as num?)?.toInt() ?? 0,
    generatedAt:
        DateTime.tryParse(json['generatedAt'] as String? ?? '')?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    files: {
      for (final entry
          in (json['files'] as Map<String, Object?>? ?? const {}).entries)
        entry.key: SyncEntry.fromJson(
          (entry.value as Map?)?.cast<String, Object?>() ?? const {},
        ),
    },
  );

  List<int> encode() => GZipCodec().encode(utf8.encode(jsonEncode(toJson())));

  /// 解码失败（gzip 损坏 / JSON 非法 / 顶层不是对象 / 版本不认识）抛
  /// [FormatException]，由调用方升级成「快照损坏」错误。
  ///
  /// **绝不**降级成空快照：空快照会让 3.4 的规则把远端文件全判成「多余」而删光。
  static SyncSnapshot decode(List<int> bytes) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(GZipCodec().decode(bytes)));
    } on Object catch (error) {
      throw FormatException('snapshot.decode: ${error.runtimeType}');
    }
    if (decoded is! Map) {
      throw const FormatException('snapshot.decode: payload is not an object');
    }
    final snapshot = SyncSnapshot.fromJson(decoded.cast<String, Object?>());
    if (snapshot.version != currentVersion) {
      throw FormatException(
        'snapshot.decode: unsupported version ${snapshot.version}',
      );
    }
    return snapshot;
  }
}
