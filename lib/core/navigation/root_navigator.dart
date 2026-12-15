import 'package:material_ui/material_ui.dart';

/// 根 Navigator 的 key。
///
/// 队列里的任务真正开始执行时，发起页面可能已经被切换或销毁（例如从差异页
/// 入队后立刻跳到进度页）。口令框这类必须按需弹出的对话框要通过根导航器的
/// context 弹出，不依赖某个页面的生命周期。
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();
