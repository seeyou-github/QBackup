import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../domain/models/transfer_settings.dart';

/// 全局传输参数（「我的 → 设置 → 传输」）。
///
/// 读写都落 Settings 表，跟着配置备份一起导出。读取失败一律退回出厂值：
/// 一个坏设置不该让「开始备份」直接失败。
class TransferSettingsController extends AsyncNotifier<TransferSettings> {
  @override
  Future<TransferSettings> build() async {
    try {
      final values = await ref.watch(settingsRepositoryProvider).readAll();
      return TransferSettings.fromMap(values);
    } on Object {
      return const TransferSettings();
    }
  }

  /// 改一项：基于**当前已加载**的值算下一份，不用调用方手里的旧快照。
  ///
  /// 页面在首帧还没读到设置时拿到的是出厂值，若直接 `copyWith` 再整体写回，
  /// 会把另外三项一起写回出厂值——用户只调了并发，段长却被重置。
  Future<void> apply(TransferSettings Function(TransferSettings) edit) async {
    TransferSettings base;
    try {
      base = await future;
    } on Object {
      // 忽略：读取失败就以当前内存值为基准。
      base = state.value ?? const TransferSettings();
    }
    final next = edit(base);
    if (next == base) return;
    state = AsyncData(next);
    final repo = ref.read(settingsRepositoryProvider);
    for (final entry in next.toMap().entries) {
      await repo.setString(entry.key, entry.value);
    }
  }
}

final transferSettingsProvider =
    AsyncNotifierProvider<TransferSettingsController, TransferSettings>(
      TransferSettingsController.new,
    );

extension TransferSettingsRef on Ref {
  /// 同步快照：未加载完成时给出厂值。
  ///
  /// 传输链路全是同步入口（`upload`/`download` 里读并发数），不能为了一次
  /// 读设置把整条路径改成异步。首帧之前拿到出厂值也不影响正确性——那正好
  /// 是产品定义的默认行为。
  TransferSettings get transferSettings =>
      read(transferSettingsProvider).value ?? const TransferSettings();
}
