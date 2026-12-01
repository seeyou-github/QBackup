import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../domain/backup/auto_backup_config.dart';

/// 自动备份配置的读写（设计文档 §6.10）：持久化在 Settings 表，
/// 随配置备份一起导出/还原。
class AutoBackupConfigController extends AsyncNotifier<AutoBackupConfig> {
  @override
  Future<AutoBackupConfig> build() async {
    try {
      final all = await ref.watch(settingsRepositoryProvider).readAll();
      return AutoBackupConfig.fromSettings(all);
    } on Object {
      return const AutoBackupConfig();
    }
  }

  Future<void> save(AutoBackupConfig config) async {
    try {
      await future;
    } on Object {
      // 读取失败也允许写入
    }
    state = AsyncData(config);
    final repo = ref.read(settingsRepositoryProvider);
    for (final entry in config.toSettings().entries) {
      await repo.setString(entry.key, entry.value);
    }
  }

  Future<void> setEnabled(bool enabled) async =>
      save((await future).copyWith(enabled: enabled));
}
