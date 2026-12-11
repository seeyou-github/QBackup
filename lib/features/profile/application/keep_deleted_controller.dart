import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../domain/models/sync_trash.dart';

/// 「同步不删除文件」开关（「我的 → 设置 → 同步」），默认开。
///
/// 只管**判定为多余、需要从目标端清掉**的条目：开启时它们被挪进目标端
/// 同步根下的 `.Delete/`，保留原来的相对路径，用户手动删；关闭时恢复真删。
///
/// 读设置失败一律按默认（开）处理：一个读不出来的开关，不该变成「悄悄真删」。
class KeepDeletedController extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    try {
      return SyncTrash.parse(
        await ref
            .watch(settingsRepositoryProvider)
            .getString(SyncTrash.settingKey),
      );
    } on Object {
      return SyncTrash.defaultEnabled;
    }
  }

  Future<void> set(bool enabled) async {
    state = AsyncData(enabled);
    try {
      await ref
          .read(settingsRepositoryProvider)
          .setString(SyncTrash.settingKey, enabled ? 'true' : 'false');
    } on Object {
      // 写不进去就只在本次会话生效：开关已经动了，不该回滚成旧状态。
    }
  }
}

final keepDeletedProvider = AsyncNotifierProvider<KeepDeletedController, bool>(
  KeepDeletedController.new,
);

/// 界面用：设置还没读出来时按默认（开）显示，避免开关先闪一下「关」。
final keepDeletedEnabledProvider = Provider<bool>(
  (ref) => ref.watch(keepDeletedProvider).value ?? SyncTrash.defaultEnabled,
);
