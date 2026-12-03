import '../rules/path_utils.dart';
import 'compress_config.dart';
import 'remote_config.dart';
import 'sync_direction.dart';

enum TransferMode { direct, compress }

/// 校验方式。
///
/// - [size]：只比「文件大小 + 修改时间」，不读文件内容。默认档，最快；
///   代价是内容变了但大小与时间都没变时检测不到。
/// - [md5] / [sha1] / [sha256]：大小相同且时间变了时按摘要比对，能发现
///   「改过但大小没变」的文件。
///
/// 枚举名 `size` 是为兼容已落库的值保留的，语义已经包含修改时间。
enum ChecksumPolicy { size, md5, sha1, sha256 }

/// 该策略是否需要读取文件内容来生成摘要。
///
/// `size` 档只比大小与修改时间，任何地方都不该为它读文件。
bool policyUsesDigest(ChecksumPolicy policy) => policy != ChecksumPolicy.size;

enum LocalRootKind { path, saf }

class LocalRoot {
  const LocalRoot.path(this.path) : kind = LocalRootKind.path;

  const LocalRoot.saf(this.path) : kind = LocalRootKind.saf;

  final LocalRootKind kind;
  final String path;

  factory LocalRoot.fromJson(Map<String, dynamic> json) {
    final kind = _enumByName(
      LocalRootKind.values,
      json['kind'] as String?,
      LocalRootKind.path,
    );
    final path = json['path'] as String? ?? '';
    return switch (kind) {
      LocalRootKind.path => LocalRoot.path(path),
      LocalRootKind.saf => LocalRoot.saf(path),
    };
  }

  Map<String, dynamic> toJson() => {'kind': kind.name, 'path': path};
}

class Concurrency {
  const Concurrency({this.upload = 3, this.download = 3});

  static const min = 1;
  static const max = 16;

  final int upload;
  final int download;

  bool get isValid =>
      upload >= min && upload <= max && download >= min && download <= max;

  factory Concurrency.fromJson(Map<String, dynamic> json) => Concurrency(
    upload: json['upload'] as int? ?? 3,
    download: json['download'] as int? ?? 3,
  );

  Map<String, dynamic> toJson() => {'upload': upload, 'download': download};
}

class Task {
  const Task({
    required this.id,
    required this.name,
    this.description = '',
    required this.direction,
    this.mode = TransferMode.direct,
    this.checksum = ChecksumPolicy.size,
    required this.local,
    this.compress,
    required this.remote,
    this.concurrency = const Concurrency(),
    this.deleteGuardEnabled = true,
    this.maxDelete = 500,
    this.modifyWindow = const Duration(seconds: 1),
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String description;
  final SyncDirection direction;
  final TransferMode mode;
  final ChecksumPolicy checksum;
  final LocalRoot local;
  final CompressConfig? compress;
  final RemoteTarget remote;
  final Concurrency concurrency;
  final bool deleteGuardEnabled;
  final int maxDelete;
  final Duration modifyWindow;
  final double sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// 压缩任务：只把一级子文件夹压成 zip，不做任何同步。
  ///
  /// 与同步任务共用一张表，靠 [mode] 区分——两者的运行、界面、快照完全不同，
  /// 但「名称/描述/置顶/排序」这些外壳能力没必要各写一份。
  bool get isCompress => mode == TransferMode.compress;

  Task copyWith({
    String? id,
    String? name,
    String? description,
    SyncDirection? direction,
    TransferMode? mode,
    ChecksumPolicy? checksum,
    LocalRoot? local,
    CompressConfig? compress,
    bool clearCompress = false,
    RemoteTarget? remote,
    Concurrency? concurrency,
    bool? deleteGuardEnabled,
    int? maxDelete,
    Duration? modifyWindow,
    double? sortOrder,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => Task(
    id: id ?? this.id,
    name: name ?? this.name,
    description: description ?? this.description,
    direction: direction ?? this.direction,
    mode: mode ?? this.mode,
    checksum: checksum ?? this.checksum,
    local: local ?? this.local,
    compress: clearCompress ? null : (compress ?? this.compress),
    remote: remote ?? this.remote,
    concurrency: concurrency ?? this.concurrency,
    deleteGuardEnabled: deleteGuardEnabled ?? this.deleteGuardEnabled,
    maxDelete: maxDelete ?? this.maxDelete,
    modifyWindow: modifyWindow ?? this.modifyWindow,
    sortOrder: sortOrder ?? this.sortOrder,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  /// 返回错误码列表，空表示合法。
  List<String> validate() {
    final errors = <String>[];
    if (id.trim().isEmpty) errors.add('task.id.empty');

    final nameRunes = name.runes.length;
    if (name.trim().isEmpty) {
      errors.add('task.name.empty');
    } else if (nameRunes > 40) {
      errors.add('task.name.tooLong');
    }
    if (description.runes.length > 200) errors.add('task.description.tooLong');

    if (local.path.trim().isEmpty) errors.add('task.local.empty');
    // 压缩任务只落在本地，没有远端目标，也就没有远端路径可校验。
    if (mode == TransferMode.compress) {
      // 压缩产物目录由 CompressConfig 校验（见下方 compress.validate）。
    } else if (remote is LocalTarget) {
      // 「本地设备」的目标是本机绝对目录，其余远端设备要相对设备根的路径。
      final error = PathUtils.validateAbsolute(remote.path);
      if (error != null) errors.add('task.remote.invalid ($error)');
    } else if (remote.path.isNotEmpty) {
      final error = PathUtils.validateRelative(remote.path);
      if (error != null) errors.add('task.remote.invalid ($error)');
    }

    final compress = this.compress;
    if (mode == TransferMode.compress) {
      if (direction.isRemoteToLocal) {
        errors.add('task.compress.remoteToLocal');
      }
      if (compress == null) {
        errors.add('task.compress.missing');
      }
    }
    if (compress != null) {
      errors.addAll(compress.validate());
      final output = compress.outputPath;
      if (output.trim().isNotEmpty &&
          local.path.trim().isNotEmpty &&
          (PathUtils.samePath(output, local.path) ||
              PathUtils.isWithin(output, local.path) ||
              PathUtils.isWithin(local.path, output))) {
        errors.add('task.compress.outputOverlapsLocal');
      }
    }

    if (maxDelete < 0) errors.add('task.maxDelete.range');
    if (!concurrency.isValid) errors.add('task.concurrency.range');
    if (modifyWindow.isNegative) errors.add('task.modifyWindow.negative');
    if (sortOrder.isNaN) errors.add('task.sortOrder.nan');
    return errors;
  }

  factory Task.fromJson(Map<String, dynamic> json) => Task(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    description: json['description'] as String? ?? '',
    direction: _enumByName(
      SyncDirection.values,
      json['direction'] as String?,
      SyncDirection.localToRemoteSync,
    ),
    mode: _enumByName(
      TransferMode.values,
      json['mode'] as String?,
      TransferMode.direct,
    ),
    checksum: _enumByName(
      ChecksumPolicy.values,
      json['checksum'] as String?,
      ChecksumPolicy.size,
    ),
    local: LocalRoot.fromJson(_mapOf(json['local'])),
    compress: json['compress'] is Map
        ? CompressConfig.fromJson(_mapOf(json['compress']))
        : null,
    remote: RemoteTarget.fromJson(_mapOf(json['remote'])),
    concurrency: Concurrency.fromJson(_mapOf(json['concurrency'])),
    deleteGuardEnabled: json['deleteGuardEnabled'] as bool? ?? true,
    maxDelete: json['maxDelete'] as int? ?? 500,
    modifyWindow: Duration(
      milliseconds: json['modifyWindowMs'] as int? ?? 1000,
    ),
    sortOrder: (json['sortOrder'] as num?)?.toDouble() ?? 0,
    createdAt: _dateOf(json['createdAt']),
    updatedAt: _dateOf(json['updatedAt']),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'direction': direction.name,
    'mode': mode.name,
    'checksum': checksum.name,
    'local': local.toJson(),
    if (compress != null) 'compress': compress!.toJson(),
    'remote': remote.toJson(),
    'concurrency': concurrency.toJson(),
    'deleteGuardEnabled': deleteGuardEnabled,
    'maxDelete': maxDelete,
    'modifyWindowMs': modifyWindow.inMilliseconds,
    'sortOrder': sortOrder,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };
}

DateTime _dateOf(Object? value) {
  if (value is String) {
    final parsed = DateTime.tryParse(value);
    if (parsed != null) return parsed;
  }
  return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}

Map<String, dynamic> _mapOf(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};

T _enumByName<T extends Enum>(List<T> values, String? name, T fallback) {
  if (name == null) return fallback;
  for (final value in values) {
    if (value.name == name) return value;
  }
  throw FormatException('Unknown enum value: $name');
}
