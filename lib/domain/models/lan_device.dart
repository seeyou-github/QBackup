/// 局域网里发现/已配对的一台设备（接收端）。
///
/// [fingerprint] 是设备证书指纹，是永久身份；[host] 一律取「收到 UDP 包时的
/// 来源地址」，不信任包里自称的 IP（多网卡 / VPN 时也不会连错地方）。
class LanDevice {
  const LanDevice({
    required this.fingerprint,
    required this.alias,
    required this.platform,
    required this.host,
    required this.port,
    required this.lastSeenAt,
    this.protocol = 1,
  });

  final String fingerprint;
  final String alias;
  final String platform;
  final String host;
  final int port;
  final DateTime lastSeenAt;
  final int protocol;

  String get shortFingerprint => fingerprint.length <= 8
      ? fingerprint
      : fingerprint.substring(0, 8);

  bool isOnlineAt(
    DateTime now, {
    Duration ttl = const Duration(seconds: 15),
  }) => now.difference(lastSeenAt) < ttl;

  LanDevice copyWith({
    String? alias,
    String? platform,
    String? host,
    int? port,
    DateTime? lastSeenAt,
    int? protocol,
  }) => LanDevice(
    fingerprint: fingerprint,
    alias: alias ?? this.alias,
    platform: platform ?? this.platform,
    host: host ?? this.host,
    port: port ?? this.port,
    lastSeenAt: lastSeenAt ?? this.lastSeenAt,
    protocol: protocol ?? this.protocol,
  );

  @override
  String toString() => 'LanDevice($alias, $host:$port, $shortFingerprint)';
}
