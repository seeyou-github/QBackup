import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';

/// 设置键：是否隐藏「压缩」分类（Android 专用）。
const hideCompressSettingKey = 'ui.hideCompress';

/// 供路由层**同步**读取的可见性标记。
///
/// `GoRouter.redirect` 是同步函数，拿不到 `WidgetRef`；这里用一个可监听的值
/// 把异步设置接过去：控制器算出结果就写进来，路由器用 `refreshListenable`
/// 立刻重新判定当前路由。默认 false（显示），与「未知时别挡路」一致。
final compressRouteHidden = ValueNotifier<bool>(false);

/// 这个开关是否对当前平台生效。
///
/// 只有 Android 隐藏压缩页（窄屏放不下五类，压缩又是低频操作）；桌面端导航栏
/// 放得下，没有理由藏起来。
///
/// 刻意用 `Platform.isAndroid` 而不是 `defaultTargetPlatform`：widget 测试在
/// 桌面跑，`defaultTargetPlatform` 却默认是 android，用它会让所有测试都以为
/// 自己在手机上、把压缩页藏起来。测试要验证隐藏态时 override 这个 provider。
final hideCompressAppliesProvider = Provider<bool>((ref) => Platform.isAndroid);

/// 「隐藏压缩页面」开关（「我的 → 设置 → 外观」），默认开。
///
/// 隐藏的是**入口与页面**，不是数据：压缩任务、快照、产物原封不动地留着，
/// 关掉开关立刻能看到。这样才能让人放心地当作「手机上不看它」来用。
class HideCompressController extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    if (!ref.watch(hideCompressAppliesProvider)) {
      publishHidden(false);
      return false;
    }
    var hidden = true;
    try {
      // 缺省（键不存在）就是开：用户装好新版本首先看到的是四类导航。
      hidden =
          await ref
              .watch(settingsRepositoryProvider)
              .getString(hideCompressSettingKey) !=
          'false';
    } on Object {
      // 读设置失败按默认值处理，不因为一个读不到的开关把压缩页藏没。
      hidden = true;
    }
    publishHidden(hidden);
    return hidden;
  }

  /// 把结果交给路由层，但**不在构建期同步通知**。
  ///
  /// `build()` 往往是在外壳 build 过程中被首次 watch 的；此时直接改
  /// [compressRouteHidden] 会让 GoRouter 在 build 阶段 `setState`，抛出
  /// 「setState() called during build」。推到微任务，路由在稳定状态下改道。
  @protected
  void publishHidden(bool hidden) {
    if (compressRouteHidden.value == hidden) return;
    Future.microtask(() {
      if (!ref.mounted) return;
      compressRouteHidden.value = hidden;
    });
  }

  Future<void> set(bool hidden) async {
    // 桌面端没有这个开关，写进来（比如恢复配置包）也不该让运行时少一个分类。
    if (!ref.read(hideCompressAppliesProvider)) return;
    state = AsyncData(hidden);
    // 开关一合上，当前若停在压缩页要立刻换成「同步」（微任务，同 build）。
    publishHidden(hidden);
    try {
      await ref
          .read(settingsRepositoryProvider)
          .setString(hideCompressSettingKey, hidden ? 'true' : 'false');
    } on Object {
      // 写不进去就只在本次会话生效：开关已经动了，不该回滚成旧状态。
    }
  }
}

final hideCompressProvider =
    AsyncNotifierProvider<HideCompressController, bool>(
      HideCompressController.new,
    );

/// 「压缩分类现在是否应该隐藏」：平台是否生效 × 用户设置。
///
/// 界面统一读这个，不要在别处再拼一次平台判断——否则桌面端会因为一份
/// `ui.hideCompress=true` 的配置莫名其妙少一个分类。
final compressPageHiddenProvider = Provider<bool>((ref) {
  if (!ref.watch(hideCompressAppliesProvider)) return false;
  // 设置还没读出来时按默认（隐藏）算，避免 Android 上先闪出一个马上消失的
  // 导航项；桌面端在上面已经短路返回，不受影响。
  return ref.watch(hideCompressProvider).value ?? true;
});
