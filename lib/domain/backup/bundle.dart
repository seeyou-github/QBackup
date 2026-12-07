import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../core/errors/app_error.dart';
import '../models/compress_task_snapshot.dart';
import '../models/remote.dart';
import '../models/task.dart';
import '../rules/rule_codec.dart';

/// 备份包覆盖的数据域（设计文档 §6.10）。
///
/// [compressSnapshot] 是压缩任务快照（源文件与压缩包两边的校验值），
/// 没有它还原后所有压缩任务都会被当成「首次执行」而全量重压。
enum BackupScope { settings, remotes, tasks, excludes, compressSnapshot }

/// 包内 `manifest.json`（设计文档 §6.10）：说明包是什么、谁写的、能不能被当前
/// 版本读。
class BackupManifest {
  const BackupManifest({
    required this.schemaVersion,
    required this.appVersion,
    required this.platform,
    required this.exportedAt,
    required this.scope,
    this.includesCredentials = false,
  });

  /// 包类型标记，防止把别的 zip 当备份包导入。
  static const type = 'qbackup';

  final int schemaVersion;
  final String appVersion;

  /// 产出该包的平台：`android` / `windows`（恢复列表按此过滤并标注来源）。
  final String platform;
  final DateTime exportedAt;
  final Set<BackupScope> scope;

  /// v1 恒为 false：口令只存在系统安全存储，任何情况下都不写进包里。
  final bool includesCredentials;

  bool covers(BackupScope value) => scope.contains(value);

  Map<String, Object?> toJson() => {
    'type': type,
    'schemaVersion': schemaVersion,
    'appVersion': appVersion,
    'platform': platform,
    'exportedAt': exportedAt.toUtc().toIso8601String(),
    'scope': [for (final item in scope) item.name]..sort(),
    'includesCredentials': includesCredentials,
  };

  factory BackupManifest.fromJson(Map<String, Object?> json) {
    if (json['type'] != type) {
      throw const AppError(AppErrorCategory.config, code: 'bundle.notQBackup');
    }
    final version = (json['schemaVersion'] as num?)?.toInt();
    if (version == null) {
      throw const AppError(
        AppErrorCategory.config,
        code: 'bundle.manifest.invalid',
      );
    }
    return BackupManifest(
      schemaVersion: version,
      appVersion: json['appVersion'] as String? ?? '',
      platform: json['platform'] as String? ?? '',
      exportedAt:
          DateTime.tryParse(json['exportedAt'] as String? ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      scope: {
        for (final name in (json['scope'] as List?)?.whereType<String>() ?? [])
          for (final value in BackupScope.values)
            if (value.name == name) value,
      },
      includesCredentials: json['includesCredentials'] as bool? ?? false,
    );
  }
}

/// 迁移器：把版本 N 的包内文件升到版本 N+1。
typedef BundleMigrator = Map<String, List<int>> Function(
  Map<String, List<int>> files,
);

/// 应用自身配置的备份包（设计文档 §6.10）：纯数据 + 编解码，不碰 IO。
///
/// 包内布局：
///
/// ```
/// manifest.json   {type, schemaVersion, appVersion, platform, exportedAt, scope}
/// settings.json   {"<key>": "<value>", ...}
/// remotes.json    [RemoteConfig...]
/// tasks.json      [Task...]
/// excludes.json   {"dirs": [...], "files": [...]}
/// compress_snapshot.json  {"version": 1, "tasks": {"<taskId>": {...}}}
/// ```
///
/// 包内是按域拆开的**导出格式**，与本地 `config/settings.json` 的分段结构不同：
/// 导入时由各仓储分别写回自己那一段。
class BackupBundle {
  const BackupBundle({
    required this.manifest,
    this.settings = const {},
    this.remotes = const [],
    this.tasks = const [],
    this.excludes = const ExcludeRuleSet(),
    this.snapshots = const {},
  });

  /// 当前写出的包版本。
  static const currentSchemaVersion = 1;

  static const manifestFile = 'manifest.json';
  static const settingsFile = 'settings.json';
  static const remotesFile = 'remotes.json';
  static const tasksFile = 'tasks.json';
  static const excludesFile = 'excludes.json';
  static const snapshotFile = 'compress_snapshot.json';

  /// 版本 N → N+1 的迁移器。当前只有 v1，暂无迁移步骤。
  static const defaultMigrators = <int, BundleMigrator>{};

  final BackupManifest manifest;
  final Map<String, String> settings;
  final List<RemoteConfig> remotes;
  final List<Task> tasks;
  final ExcludeRuleSet excludes;

  /// 压缩任务快照：taskId → 该任务上次执行后的源文件/压缩包状态。
  final Map<String, CompressTaskSnapshot> snapshots;

  bool get isEmpty =>
      tasks.isEmpty &&
      remotes.isEmpty &&
      settings.isEmpty &&
      excludes.isEmpty &&
      snapshots.isEmpty;

  /// 内容摘要：按文件名排序后对「文件名 + 内容」做 sha256。
  ///
  /// 自动备份靠它判断「配置没变就不重复上传」。
  String get digest {
    final hasher = _DigestSink();
    final sink = sha256.startChunkedConversion(hasher);
    final files = encodeFiles();
    for (final name in files.keys.toList()..sort()) {
      sink.add(utf8.encode(name));
      sink.add(const [0]);
      sink.add(files[name]!);
    }
    sink.close();
    return hasher.value?.toString() ?? '';
  }

  /// 文件名 → UTF-8 内容，供 zip 写入层直接消费。
  Map<String, List<int>> encodeFiles() {
    final files = <String, List<int>>{
      manifestFile: _encodeJson(manifest.toJson()),
    };
    if (manifest.covers(BackupScope.settings)) {
      files[settingsFile] = _encodeJson(settings);
    }
    if (manifest.covers(BackupScope.remotes)) {
      files[remotesFile] = _encodeJson([
        for (final remote in remotes) remote.toJson(),
      ]);
    }
    if (manifest.covers(BackupScope.tasks)) {
      files[tasksFile] = _encodeJson([for (final task in tasks) task.toJson()]);
    }
    if (manifest.covers(BackupScope.excludes)) {
      files[excludesFile] = _encodeJson(excludes.toJson());
    }
    if (manifest.covers(BackupScope.compressSnapshot)) {
      // 快照为空也要写：还原据此清空本地快照，而不是「猜着保留」。
      files[snapshotFile] = _encodeJson({
        'version': 1,
        'tasks': {
          for (final entry in snapshots.entries)
            entry.key: entry.value.toJson(),
        },
      });
    }
    return files;
  }

  /// 从包内文件解码。结构性问题一律抛 [AppError]（category=config），
  /// 由 UI 映射成可读提示；不抛裸异常，避免还原流程里出现未捕获错误。
  static BackupBundle decode(
    Map<String, List<int>> files, {
    Map<int, BundleMigrator> migrators = defaultMigrators,
  }) {
    final manifestBytes = files[manifestFile];
    if (manifestBytes == null) {
      throw const AppError(
        AppErrorCategory.config,
        code: 'bundle.manifest.missing',
      );
    }
    final declared = BackupManifest.fromJson(_decodeObject(manifestBytes));
    if (declared.schemaVersion > currentSchemaVersion) {
      // 新包在旧版本上必须明确拒绝，不能猜着读。
      throw AppError(
        AppErrorCategory.config,
        code: 'bundle.tooNew',
        message: 'schemaVersion=${declared.schemaVersion}',
      );
    }

    final upgraded = _migrate(files, declared.schemaVersion, migrators);
    final manifest = upgraded.manifest;

    return BackupBundle(
      manifest: manifest,
      settings: manifest.covers(BackupScope.settings)
          ? _readSettings(upgraded.files)
          : const {},
      remotes: manifest.covers(BackupScope.remotes)
          ? _readList(upgraded.files, remotesFile, RemoteConfig.fromJson)
          : const [],
      tasks: manifest.covers(BackupScope.tasks)
          ? _readList(upgraded.files, tasksFile, Task.fromJson)
          : const [],
      excludes: manifest.covers(BackupScope.excludes)
          ? ExcludeRuleSet.fromJson(
              _decodeObject(_require(upgraded.files, excludesFile)),
            )
          : const ExcludeRuleSet(),
      snapshots: manifest.covers(BackupScope.compressSnapshot)
          ? _readSnapshots(upgraded.files)
          : const {},
    );
  }

  static _Upgraded _migrate(
    Map<String, List<int>> files,
    int from,
    Map<int, BundleMigrator> migrators,
  ) {
    if (from >= currentSchemaVersion) {
      return _Upgraded(
        files,
        BackupManifest.fromJson(_decodeObject(files[manifestFile]!)),
      );
    }
    var version = from;
    var current = files;
    while (version < currentSchemaVersion) {
      final migrator = migrators[version];
      if (migrator == null) {
        throw AppError(
          AppErrorCategory.config,
          code: 'bundle.migrate.missing',
          message: 'from=$version',
        );
      }
      current = migrator(current);
      version++;
    }
    // 迁移后重写 manifest 的版本号，避免下游再走一遍迁移。
    final manifest = BackupManifest.fromJson(
      _decodeObject(current[manifestFile]!),
    );
    current = {
      ...current,
      manifestFile: _encodeJson({
        ...manifest.toJson(),
        'schemaVersion': version,
      }),
    };
    return _Upgraded(
      current,
      BackupManifest.fromJson(_decodeObject(current[manifestFile]!)),
    );
  }

  static Map<String, String> _readSettings(Map<String, List<int>> files) {
    final json = _decodeObject(_require(files, settingsFile));
    return {
      for (final entry in json.entries)
        if (entry.value is String) entry.key: entry.value! as String,
    };
  }

  static List<T> _readList<T>(
    Map<String, List<int>> files,
    String name,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    final items = _decodeAny(_require(files, name));
    if (items is! List) {
      throw AppError(
        AppErrorCategory.config,
        code: 'bundle.file.invalid',
        message: name,
      );
    }
    try {
      return [
        for (final item in items)
          if (item is Map) fromJson(Map<String, dynamic>.from(item)),
      ];
    } on FormatException catch (error) {
      throw AppError(
        AppErrorCategory.config,
        code: 'bundle.file.invalid',
        message: '$name: ${error.message}',
      );
    }
  }

  /// 读压缩任务快照。
  ///
  /// 声明了该域却没有文件（旧包或手工裁剪过）：当空快照处理，让整包仍能还原，
  /// 只是压缩任务会按首次执行重建。
  static Map<String, CompressTaskSnapshot> _readSnapshots(
    Map<String, List<int>> files,
  ) {
    final bytes = files[snapshotFile];
    if (bytes == null) return const {};
    final json = _decodeObject(bytes);
    final tasks = json['tasks'];
    if (tasks is! Map) return const {};
    try {
      return {
        for (final entry in tasks.entries)
          if (entry.value is Map)
            entry.key.toString(): CompressTaskSnapshot.fromJson(
              Map<String, Object?>.from(entry.value! as Map),
            ),
      };
    } on Object catch (error) {
      throw AppError(
        AppErrorCategory.config,
        code: 'bundle.file.invalid',
        message: '$snapshotFile: ${error.runtimeType}',
      );
    }
  }

  static List<int> _require(Map<String, List<int>> files, String name) {
    final bytes = files[name];
    if (bytes == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'bundle.file.missing',
        message: name,
      );
    }
    return bytes;
  }

  static List<int> _encodeJson(Object? value) =>
      utf8.encode(const JsonEncoder.withIndent('  ').convert(value));

  static Object? _decodeAny(List<int> bytes) {
    try {
      return jsonDecode(utf8.decode(bytes));
    } on Object catch (error) {
      throw AppError(
        AppErrorCategory.config,
        code: 'bundle.json.invalid',
        message: error.runtimeType.toString(),
      );
    }
  }

  static Map<String, Object?> _decodeObject(List<int> bytes) {
    final decoded = _decodeAny(bytes);
    if (decoded is! Map) {
      throw const AppError(
        AppErrorCategory.config,
        code: 'bundle.json.invalid',
      );
    }
    return decoded.cast<String, Object?>();
  }
}

class _Upgraded {
  const _Upgraded(this.files, this.manifest);

  final Map<String, List<int>> files;
  final BackupManifest manifest;
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
