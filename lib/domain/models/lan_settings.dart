/// 局域网设置（「设置 → 局域网」）在 `settings` 段里的键名。
const String lanEnabledKey = 'lan.enabled';
const String lanDeviceNameKey = 'lan.deviceName';
const String lanPairingCodeSealedKey = 'lan.pairingCodeSealed';
const String lanReceiveRootKey = 'lan.receiveRoot';

/// 本机在局域网中的设置快照（只在内存里持有明文配对码）。
class LanSettings {
  const LanSettings({
    required this.enabled,
    required this.deviceName,
    required this.pairingCode,
    required this.receiveRoot,
  });

  /// 是否允许局域网设备连接（接收服务总开关）。
  final bool enabled;

  /// 本机在局域网中显示的名字（接收端公告的 alias）。
  final String deviceName;

  /// 本机配对码：默认 8 位大写字母/数字；自定义时非空、不超过 64 字符。
  final String pairingCode;

  /// 接收端共享根目录（对方只能浏览和写入这个目录里的内容）。
  final String receiveRoot;

  LanSettings copyWith({
    bool? enabled,
    String? deviceName,
    String? pairingCode,
    String? receiveRoot,
  }) => LanSettings(
    enabled: enabled ?? this.enabled,
    deviceName: deviceName ?? this.deviceName,
    pairingCode: pairingCode ?? this.pairingCode,
    receiveRoot: receiveRoot ?? this.receiveRoot,
  );

  @override
  String toString() =>
      'LanSettings(enabled=$enabled, name=$deviceName, root=$receiveRoot)';
}
