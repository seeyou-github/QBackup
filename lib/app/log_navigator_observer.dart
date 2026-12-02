import 'package:material_ui/material_ui.dart';

import '../core/logging/app_logger.dart';

/// 导航日志：页面进出都记一条，出问题时能还原「用户当时点了什么」。
class LogNavigatorObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _log('push', route, previousRoute);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _log('pop', route, previousRoute);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute != null) _log('replace', newRoute, oldRoute);
  }

  void _log(String action, Route<dynamic> route, Route<dynamic>? previous) {
    AppLogger.instance.debug('ui', 'nav.$action', {
      'to': _name(route),
      'from': previous == null ? '-' : _name(previous),
    });
  }

  String _name(Route<dynamic> route) =>
      route.settings.name ?? route.settings.toString();
}
