import 'dart:io';

class AppInfo {
  const AppInfo._();

  static const version = '0.1.0';
  static const stage = 'M0';
  static const displayVersion = '$version ($stage)';

  /// 本机标识，写进远端校验清单的 `deviceId` 字段。
  ///
  /// 只用于「这份清单是哪台机器写的」这类诊断，不参与任何路径、权限或
  /// 一致性判断，所以取主机名即可，不需要持久化的 UUID。
  static String get deviceLabel {
    try {
      final host = Platform.localHostname.trim();
      return host.isEmpty ? Platform.operatingSystem : host;
    } on Object {
      return '';
    }
  }
}
