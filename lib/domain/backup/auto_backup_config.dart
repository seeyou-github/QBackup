/// 自动备份配置（设计文档 §6.10、§9.9）：开关 + 目标设备 + 目录。
///
/// 手动备份也复用同一目标，避免用户在两处填不同的路径。
class AutoBackupConfig {
  const AutoBackupConfig({
    this.enabled = false,
    this.remoteId = '',
    this.path = defaultPath,
    this.keep = defaultKeep,
  });

  static const defaultPath = 'QBackup';
  static const defaultKeep = 10;

  final bool enabled;
  final String remoteId;

  /// 远端目录（相对设备根）。
  final String path;

  /// 保留份数（固定名自动备份不计入）。
  final int keep;

  bool get isReady => remoteId.isNotEmpty && path.trim().isNotEmpty;

  /// 自动备份需要「已开启 + 目标可用」两个条件同时成立。
  bool get canRun => enabled && isReady;

  AutoBackupConfig copyWith({
    bool? enabled,
    String? remoteId,
    String? path,
    int? keep,
  }) => AutoBackupConfig(
    enabled: enabled ?? this.enabled,
    remoteId: remoteId ?? this.remoteId,
    path: path ?? this.path,
    keep: keep ?? this.keep,
  );

  Map<String, String> toSettings() => {
    enabledKey: enabled ? 'true' : 'false',
    remoteKey: remoteId,
    pathKey: path,
    keepKey: '$keep',
  };

  factory AutoBackupConfig.fromSettings(Map<String, String> all) =>
      AutoBackupConfig(
        enabled: all[enabledKey] == 'true',
        remoteId: all[remoteKey] ?? '',
        path: (all[pathKey] ?? '').trim().isEmpty ? defaultPath : all[pathKey]!,
        keep: int.tryParse(all[keepKey] ?? '') ?? defaultKeep,
      );

  static const enabledKey = 'backup.auto.enabled';
  static const remoteKey = 'backup.auto.remoteId';
  static const pathKey = 'backup.auto.path';
  static const keepKey = 'backup.auto.keep';
}
