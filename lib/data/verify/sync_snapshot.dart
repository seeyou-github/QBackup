import 'dart:convert';
import 'dart:io';

/// 快照属于哪个目标目录。
///
/// 本地化后快照不再和任务绑定，靠这份身份信息回答「这是谁的账本」：
/// - `kind`：`webdav` / `lan` / `local`；
/// - `name`：远端配置名（WebDAV / 局域网设备名），本地目标为空；
/// - `path`：目标根路径（WebDAV / 局域网是相对路径，本地是绝对路径）；
/// - `id`：仅局域网目标是设备指纹。同名设备、或发送端把不同设备混在一起时，
///   靠它在 `matches` 里区分，避免共用一本账。
///
/// 它只是**校验与排查**用的：文件名才是查找键，`target` 用来发现「同名但不是
/// 同一个目标」的撞名，以及给用户/日志一个可读的身份。
class SyncSnapshotTarget {
  const SyncSnapshotTarget({
    required this.kind,
    required this.name,
    required this.path,
    this.id = '',
  });

  final String kind;
  final String name;
  final String path;
  final String id;

  Map<String, Object?> toJson() => {
    'kind': kind,
    'name': name,
    'path': path,
    if (id.isNotEmpty) 'id': id,
  };

  factory SyncSnapshotTarget.fromJson(Map<String, Object?> json) =>
      SyncSnapshotTarget(
        kind: json['kind'] as String? ?? '',
        name: json['name'] as String? ?? '',
        path: json['path'] as String? ?? '',
        id: json['id'] as String? ?? '',
      );

  /// 两个目标是不是同一个：类型、名字、路径（按 `\` / `/` 归一）；
  /// 局域网目标还要求设备指纹一致——同名不同设备绝不能共用一本账。
  ///
  /// 只有本地磁盘目标忽略路径大小写：远端（WebDAV / 局域网）路径可能大小写
  /// 敏感，`/Backup` 与 `/backup` 是两个不同的目录，不能当成同一份账本。
  bool matches(SyncSnapshotTarget other) {
    final sameKind = kind.toLowerCase() == other.kind.toLowerCase();
    if (!sameKind) return false;
    if (kind.toLowerCase() == 'lan' &&
        (id.isEmpty || other.id.isEmpty || id != other.id)) {
      return false;
    }
    if (_norm(name).toLowerCase() != _norm(other.name).toLowerCase()) {
      return false;
    }
    final left = _norm(path);
    final right = _norm(other.path);
    return kind.toLowerCase() == 'local'
        ? left.toLowerCase() == right.toLowerCase()
        : left == right;
  }

  static String _norm(String value) => value.trim().replaceAll('\\', '/');

  @override
  String toString() =>
      'SyncSnapshotTarget($kind, $name, $path${id.isEmpty ? '' : ', $id'})';
}

/// 单个文件在同步快照里的记录。
///
/// 只有 `size` / `mtime` / `md5` 三项，**刻意不带 taskId、deviceId、绝对路径**：
/// 快照要能跟着目标目录走，换了电脑、换了本地路径、重命名了源目录都能继续用。
/// `md5` 缺失的条目视为不可信（历史清单、外部工具写的），按「无快照记录」处理。
///
/// [adopted] 是例外：用户选择「接管现有内容作为基准」时，只有 size + mtime，
/// 没有摘要。这种条目允许按「大小与时间一致」跳过，但时间一变仍会重算/重传。
class SyncEntry {
  const SyncEntry({
    required this.size,
    this.mtime,
    this.md5,
    this.adopted = false,
  });

  final int size;

  /// UTC ISO-8601 文本；解析不出来时 [modified] 返回 null。
  final String? mtime;

  /// 上次确认过的内容摘要（小写十六进制）。空表示没有内容基准。
  final String? md5;

  /// 是否由「接管现有内容」生成的基准（只有 size + mtime，没有摘要）。
  final bool adopted;

  bool get hasDigest => (md5 ?? '').isNotEmpty;

  /// 能不能当作内容基准：有摘要，或者是用户明确接管的基准。
  bool get trusted => hasDigest || adopted;

  DateTime? get modified => DateTime.tryParse(mtime ?? '');

  Map<String, Object?> toJson() => {
    'size': size,
    if (mtime != null) 'mtime': mtime,
    if (md5 != null) 'md5': md5,
    if (adopted) 'adopted': true,
  };

  factory SyncEntry.fromJson(Map<String, Object?> json) => SyncEntry(
    size: (json['size'] as num?)?.toInt() ?? 0,
    mtime: json['mtime'] as String?,
    md5: json['md5'] as String?,
    adopted: json['adopted'] as bool? ?? false,
  );

  @override
  String toString() =>
      'SyncEntry(size: $size, mtime: $mtime, md5: $md5, adopted: $adopted)';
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
    this.target,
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

  /// 目标目录身份；老版本远端快照没有这一段（为空）。
  final SyncSnapshotTarget? target;

  /// 相对路径（`/` 分隔）→ 条目。
  final Map<String, SyncEntry> files;

  bool get isEmpty => files.isEmpty;

  int get length => files.length;

  SyncEntry? entryOf(String path) => files[path];

  SyncSnapshot copyWith({
    DateTime? generatedAt,
    Map<String, SyncEntry>? files,
    SyncSnapshotTarget? target,
  }) => SyncSnapshot(
    generatedAt: generatedAt ?? this.generatedAt,
    version: version,
    files: files ?? this.files,
    target: target ?? this.target,
  );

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
        adopted: previous.adopted,
      );
    }
    return SyncSnapshot(generatedAt: generatedAt, files: next, target: target);
  }

  Map<String, Object?> toJson() => {
    'version': version,
    'kind': kind,
    if (target != null) 'target': target!.toJson(),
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
    target: json['target'] is Map
        ? SyncSnapshotTarget.fromJson(
            (json['target'] as Map).cast<String, Object?>(),
          )
        : null,
    files: {
      for (final entry
          in (json['files'] as Map<String, Object?>? ?? const {}).entries)
        entry.key: SyncEntry.fromJson(
          (entry.value as Map?)?.cast<String, Object?>() ?? const {},
        ),
    },
  );

  List<int> encode() => GZipCodec().encode(utf8.encode(jsonEncode(toJson())));

  /// 本地快照文件的内容：明文 JSON（UTF-8），方便直接查看。
  String encodeJson() => jsonEncode(toJson());

  /// 解码本地快照：明文 JSON。
  ///
  /// 解码失败（JSON 非法 / 顶层不是对象 / 版本不认识）抛 [FormatException]，
  /// 由调用方升级成「快照损坏」错误。**绝不**降级成空快照：空快照会让 3.4 的
  /// 规则把目标端文件全判成「多余」而删光。
  static SyncSnapshot decodeJson(List<int> bytes) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on Object catch (error) {
      throw FormatException('snapshot.decode: ${error.runtimeType}');
    }
    return _fromDecoded(decoded);
  }

  /// 解码旧远端快照：gzip 后的 JSON。
  static SyncSnapshot decode(List<int> bytes) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(GZipCodec().decode(bytes)));
    } on Object catch (error) {
      throw FormatException('snapshot.decode: ${error.runtimeType}');
    }
    return _fromDecoded(decoded);
  }

  static SyncSnapshot _fromDecoded(Object? decoded) {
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
