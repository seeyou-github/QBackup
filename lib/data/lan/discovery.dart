import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../../core/logging/app_logger.dart';
import '../../domain/models/lan_device.dart';
import 'protocol.dart';

/// 在线设备表的上游（发现模块或测试替身）。
///
/// [LanClient] 只依赖这几个能力：拿到当前在线设备、主动发一次探测、等待
/// 某台设备出现。这样端点解析可以单测，不必真的开 UDP 端口。
abstract class LanDeviceLocator {
  List<LanDevice> get currentDevices;

  /// 立即广播/多播一次 probe，催在线设备尽快公告。
  Future<void> probeNow();

  /// 等待指纹为 [fingerprint] 的设备出现（返回时仍在线），超时返回 null。
  ///
  /// [newerThan] 非空时要求设备的最近公告时间不早于该时刻——发送端刚发完
  /// probe 时用它等待「新的回应」，避免拿在线表里已过期的旧地址直接返回。
  Future<LanDevice?> waitForDevice(
    String fingerprint, {
    Duration timeout = const Duration(seconds: 5),
    DateTime? newerThan,
  });
}

class _DiscoverySocket {
  _DiscoverySocket({
    required this.socket,
    required this.interfaceName,
    required this.addresses,
  });

  final RawDatagramSocket socket;
  final String interfaceName;
  final List<String> addresses;
}

/// UDP 局域网发现：周期公告 + 收到 probe 时回应 + 广播地址探测。
///
/// 报文格式见 [LanDiscoveryPacket]；设备地址以「收到数据包的来源 IP」为准，
/// 端口取报文里的 port（服务端端口被占时会自动退让）。
class LanDiscovery implements LanDeviceLocator {
  LanDiscovery({
    required String Function() fingerprintProvider,
    required String Function() aliasProvider,
    required String Function() platformProvider,
    required int Function() portProvider,
    required bool Function() advertiseProvider,
    DateTime Function()? clock,
  }) : _fingerprint = fingerprintProvider,
       _alias = aliasProvider,
       _platform = platformProvider,
       _port = portProvider,
       _advertise = advertiseProvider,
       _clock = clock ?? DateTime.now;

  final String Function() _fingerprint;
  final String Function() _alias;
  final String Function() _platform;
  final int Function() _port;
  final bool Function() _advertise;
  final DateTime Function() _clock;

  final List<_DiscoverySocket> _sockets = [];
  final Map<String, LanDevice> _devices = {};
  final StreamController<void> _changes = StreamController<void>.broadcast();
  final Map<String, DateTime> _lastProbeReply = {};
  Timer? _timer;
  bool _started = false;
  int _ticks = 0;
  String _interfaceSignature = '';

  Stream<void> get changes => _changes.stream;

  bool get isRunning => _started;

  @override
  List<LanDevice> get currentDevices {
    final now = _clock();
    final list = _devices.values.where((d) => d.isOnlineAt(now)).toList()
      ..sort((a, b) => a.alias.compareTo(b.alias));
    return list;
  }

  LanDevice? deviceOf(String fingerprint) => _devices[fingerprint];

  Future<void> start() async {
    if (_started) return;
    _started = true;
    await _bindSockets();
    _timer = Timer.periodic(lanAnnounceInterval, (_) => _tick());
    // 启动时立刻公告自己并探测别人（不阻塞启动）。
    unawaited(announceNow(probe: true));
    AppLogger.instance.info('lan', 'discovery.started', {
      'sockets': _sockets.length,
      'port': lanDiscoveryPort,
      'advertise': _advertise(),
    });
  }

  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    _timer?.cancel();
    _timer = null;
    if (_advertise()) {
      await _sendPacket(
        _buildPacket(LanDiscoveryPacket.typeGoodbye),
        includeBroadcast: false,
      );
    }
    for (final item in _sockets) {
      try {
        item.socket.close();
      } on Object {
        // 已关闭。
      }
    }
    _sockets.clear();
    _devices.clear();
    _emitChange();
  }

  /// 立即发送一次公告（advertise 开启时）与/或 probe。
  ///
  /// [probe] 为真时额外广播到各网段广播地址与 255.255.255.255；普通周期公告
  /// 只发多播，减少路由器上的广播噪音。
  Future<void> announceNow({bool probe = false}) async {
    if (!_started) return;
    if (_advertise()) {
      await _sendPacket(
        _buildPacket(LanDiscoveryPacket.typeAnnounce),
        includeBroadcast: true,
        includeGlobalBroadcast: probe,
      );
    }
    if (probe) {
      await _sendPacket(
        _buildPacket(LanDiscoveryPacket.typeProbe),
        includeBroadcast: true,
        includeGlobalBroadcast: true,
      );
    }
  }

  @override
  Future<void> probeNow() async {
    if (!_started) return;
    await _sendPacket(
      _buildPacket(LanDiscoveryPacket.typeProbe),
      includeBroadcast: true,
      includeGlobalBroadcast: true,
    );
  }

  @override
  Future<LanDevice?> waitForDevice(
    String fingerprint, {
    Duration timeout = const Duration(seconds: 5),
    DateTime? newerThan,
  }) async {
    final deadline = _clock().add(timeout);
    while (true) {
      final now = _clock();
      final device = _devices[fingerprint];
      if (device != null &&
          device.isOnlineAt(now) &&
          (newerThan == null || !device.lastSeenAt.isBefore(newerThan))) {
        return device;
      }
      if (!now.isBefore(deadline)) return null;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  LanDiscoveryPacket _buildPacket(String type) => LanDiscoveryPacket(
    type: type,
    fingerprint: _fingerprint(),
    alias: _alias(),
    platform: _platform(),
    port: _port(),
  );

  Future<void> _tick() async {
    _ticks++;
    // 每 6 个周期（约 30 秒）检查一次网卡是否变化；变化了重建 UDP 套接字。
    if (_ticks % 6 == 0) {
      await _refreshInterfacesIfChanged();
    }
    await announceNow();
    _pruneExpired();
  }

  void _pruneExpired() {
    final now = _clock();
    final before = _devices.length;
    _devices.removeWhere((_, device) => !device.isOnlineAt(now));
    if (_devices.length != before) _emitChange();
  }

  Future<void> _refreshInterfacesIfChanged() async {
    try {
      final interfaces = await _networkInterfaces();
      final signature = interfaces
          .map((i) => '${i.name}:${i.addresses.join(',')}')
          .join('|');
      if (signature == _interfaceSignature) return;
      AppLogger.instance.info('lan', 'discovery.interfacesChanged', {
        'signature': signature,
      });
      await _bindSockets();
      await announceNow(probe: true);
    } on Object catch (error) {
      AppLogger.instance.warn('lan', 'discovery.refreshFailed', {
        'error': '$error',
      });
    }
  }

  Future<List<_NetInterface>> _networkInterfaces() async {
    final all = await NetworkInterface.list(
      includeLoopback: false,
      type: InternetAddressType.IPv4,
    );
    final result = <_NetInterface>[];
    for (final item in all) {
      final addresses = item.addresses
          .where((a) => !a.isLoopback && !a.address.startsWith('169.254.'))
          .map((a) => a.address)
          .toList(growable: false);
      if (addresses.isEmpty) continue;
      result.add(_NetInterface(item.name, addresses));
    }
    return result;
  }

  Future<void> _bindSockets() async {
    for (final item in _sockets) {
      try {
        item.socket.close();
      } on Object {
        // 忽略。
      }
    }
    _sockets.clear();
    final interfaces = await _networkInterfaces();
    _interfaceSignature = interfaces
        .map((i) => '${i.name}:${i.addresses.join(',')}')
        .join('|');
    final multicastAddress = InternetAddress(lanMulticastGroup);
    for (final networkInterface in interfaces) {
      RawDatagramSocket? socket;
      try {
        socket = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          lanDiscoveryPort,
          reuseAddress: true,
          reusePort: true,
        );
        socket
          ..multicastHops = 1
          ..multicastLoopback = true
          ..readEventsEnabled = true
          ..broadcastEnabled = true;
        try {
          socket.joinMulticast(
            multicastAddress,
            await _lookupInterface(networkInterface.name),
          );
        } on Object {
          // 某些网卡不支持多播：仍用该套接字发广播探测。
        }
        final item = _DiscoverySocket(
          socket: socket,
          interfaceName: networkInterface.name,
          addresses: networkInterface.addresses,
        );
        _sockets.add(item);
        socket.listen((event) => _onSocketEvent(item, event));
      } on Object catch (error) {
        socket?.close();
        AppLogger.instance.warn('lan', 'discovery.bindFailed', {
          'interface': networkInterface.name,
          'error': '$error',
        });
      }
    }
    if (_sockets.isEmpty) {
      // 兜底：绑定一个 anyIPv4 套接字（Windows 上 reusePort 行为与 Unix 不同）。
      try {
        final socket = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          lanDiscoveryPort,
          reuseAddress: true,
        );
        socket
          ..multicastHops = 1
          ..multicastLoopback = true
          ..readEventsEnabled = true
          ..broadcastEnabled = true;
        try {
          socket.joinMulticast(multicastAddress);
        } on Object {
          // 忽略。
        }
        final item = _DiscoverySocket(
          socket: socket,
          interfaceName: 'default',
          addresses: [
            for (final i in interfaces) ...i.addresses,
          ],
        );
        _sockets.add(item);
        socket.listen((event) => _onSocketEvent(item, event));
      } on Object catch (error) {
        AppLogger.instance.warn('lan', 'discovery.bindFallbackFailed', {
          'error': '$error',
        });
      }
    }
  }

  void _onSocketEvent(_DiscoverySocket item, RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    try {
      final datagram = item.socket.receive();
      if (datagram == null) return;
      _handleDatagram(datagram);
    } on Object catch (error) {
      AppLogger.instance.debug('lan', 'discovery.receiveFailed', {
        'error': '$error',
      });
    }
  }

  void _handleDatagram(Datagram datagram) {
    final packet = LanDiscoveryPacket.tryParse(datagram.data);
    if (packet == null) return;
    if (packet.fingerprint == _fingerprint()) return;
    final host = datagram.address.address;
    if (host.isEmpty) return;
    final now = _clock();
    if (packet.type == LanDiscoveryPacket.typeGoodbye) {
      if (_devices.remove(packet.fingerprint) != null) _emitChange();
      return;
    }
    final previous = _devices[packet.fingerprint];
    final updated = LanDevice(
      fingerprint: packet.fingerprint,
      alias: packet.alias,
      platform: packet.platform,
      host: host,
      port: packet.port,
      lastSeenAt: now,
      protocol: packet.protocol,
    );
    _devices[packet.fingerprint] = updated;
    final changed =
        previous == null ||
        previous.alias != updated.alias ||
        previous.host != updated.host ||
        previous.port != updated.port ||
        previous.platform != updated.platform;
    if (changed) {
      AppLogger.instance.info('lan', 'discovery.device', {
        'fingerprint': updated.shortFingerprint,
        'alias': updated.alias,
        'endpoint': '${updated.host}:${updated.port}',
      });
      _emitChange();
    }
    if (packet.type == LanDiscoveryPacket.typeProbe && _advertise()) {
      _replyToProbe(host);
    }
  }

  /// 收到 probe 后随机延迟 0～300ms 公告一次；同一来源 1 秒内最多回一次。
  void _replyToProbe(String host) {
    final now = _clock();
    final last = _lastProbeReply[host];
    if (last != null && now.difference(last) < const Duration(seconds: 1)) {
      return;
    }
    _lastProbeReply[host] = now;
    final delay = Random().nextInt(300);
    Timer(Duration(milliseconds: delay), () {
      if (!_started || !_advertise()) return;
      unawaited(
        _sendPacket(
          _buildPacket(LanDiscoveryPacket.typeAnnounce),
          includeBroadcast: true,
        ),
      );
    });
  }

  Future<void> _sendPacket(
    LanDiscoveryPacket packet, {
    required bool includeBroadcast,
    bool includeGlobalBroadcast = false,
  }) async {
    if (_sockets.isEmpty) return;
    final bytes = packet.encode();
    final multicast = InternetAddress(lanMulticastGroup);
    final targets = <InternetAddress>[
      if (includeBroadcast) ...[
        for (final target in _broadcastTargets())
          InternetAddress(target),
        if (includeGlobalBroadcast) InternetAddress('255.255.255.255'),
      ],
    ];
    for (final item in _sockets) {
      try {
        item.socket.send(bytes, multicast, lanDiscoveryPort);
      } on Object catch (error) {
        AppLogger.instance.debug('lan', 'discovery.sendMulticastFailed', {
          'interface': item.interfaceName,
          'error': '$error',
        });
      }
      for (final target in targets) {
        try {
          item.socket.send(bytes, target, lanDiscoveryPort);
        } on Object {
          // 某些网卡不支持广播：忽略，保留多播。
        }
      }
    }
  }

  Set<String> _broadcastTargets() {
    final targets = <String>{};
    for (final item in _sockets) {
      for (final ip in item.addresses) {
        final parts = ip.split('.');
        if (parts.length != 4) continue;
        targets.add('${parts[0]}.${parts[1]}.${parts[2]}.255');
      }
    }
    return targets;
  }

  void _emitChange() {
    if (!_changes.isClosed) _changes.add(null);
  }
}

/// 轻量网卡描述：只保留发现需要的名字与 IPv4 地址（便于测试与签名比较）。
class _NetInterface {
  const _NetInterface(this.name, this.addresses);

  final String name;
  final List<String> addresses;
}

/// 按名字重新取系统网卡对象（joinMulticast 需要 NetworkInterface）。
Future<NetworkInterface> _lookupInterface(String name) async {
  final all = await NetworkInterface.list(
    includeLoopback: false,
    type: InternetAddressType.IPv4,
  );
  for (final item in all) {
    if (item.name == name) return item;
  }
  throw StateError('network interface $name not found');
}
