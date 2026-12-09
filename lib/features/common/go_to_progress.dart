import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// 执行任务后跳到进度页。
///
/// 任务详情页（差异页）是压在「同步」/「压缩」分支上的子路由，直接
/// `go('/progress')` 只切分支，那层详情页还留在分支栈里——切回去又看到它。
///
/// 所以先把详情页 pop 掉，**并且等这一帧把分支栈更新完**再切分支：pop 与 go 落在
/// 同一帧时，`go` 用的还是 pop 之前的栈，详情页照样残留；更糟的是路由配置与分支
/// 自己保存的栈从此对不上，用户回到该分类后那张详情页既退不出去、也点不动返回。
///
/// pop 之后本页会被 dispose，所以这里先取好 [GoRouter] 引用，之后不再碰 context。
Future<void> goToProgress(BuildContext context) async {
  final router = GoRouter.of(context);
  if (router.canPop()) {
    router.pop();
    // pop 只改了路由配置，各分支自己的栈要等下一次 build 才同步。
    await SchedulerBinding.instance.endOfFrame;
  }
  router.go('/progress');
}
