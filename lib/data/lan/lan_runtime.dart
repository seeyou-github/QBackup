import 'dart:async';
import 'dart:io';

import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../core/platform/device_name.dart';
import '../../domain/models/lan_device.dart';
import '../../domain/models/lan_incoming.dart';
import '../../domain/models/lan_settings.dart';
import '../../platform/lan_foreground_service.dart';
import 'discovery.dart';
import 'identity.dart';
import 'protocol.dart';
import 'server.dart';

/// 局域网运行状态（设置页展示用）。
class LanRuntimeStatus {
  const LanRuntimeStatus({
    this.listening = false,
    this.port = 0,
    this.fingerprint = '',
    this.error,
  });

  final bool listening;
  final int port;
  final String fingerprint;
  final String? error;
}

/// 局域网运行时：身份、接收服务（LanServer）、UDP 发现（LanDiscovery）的生命周期。
///
/// 应用启动后由 main 调用 [start]：加载身份 → 按设置启动 HTTPS 接收服务 →
/// 启动发现（即使关闭接收也保持监听，作为发送端仍能发现别的设备）。
/// 设置页改动后调用 [reloadSettings] 即时生效。
class LanRuntime implements LanDeviceLocator {
  LanRuntime({
    required this._loadSettings,
    DateTime Function()? clock,
    LanForegroundService? foregroundService,
  }) : _clock = clock ?? DateTime.now,
       _foreground = foregroundService ?? LanForegroundService();

  final Future<LanSettings> Function() _loadSettings;
  final DateTime Function() _clock;
  final LanForegroundService _foreground;

  LanIdentity? _identity;
  Future<LanIdentity>? _identityFuture;
  LanSettings? _settings;
  LanDiscovery? _discovery;
  StreamSubscription<void>? _discoverySub;
  LanServer? _server;
  final StreamController<void> _deviceChanges =
      StreamController<void>.broadcast();
  final StreamController<LanRuntimeStatus> _statusCtrl =
      StreamController<LanRuntimeStatus>.broadcast();
  final StreamController<LanIncomingEvent> _incomingCtrl =
      StreamController<LanIncomingEvent>.broadcast();
  LanRuntimeStatus _status = const LanRuntimeStatus();
  Future<void>? _startFuture;
  bool _started = false;
  String? _error;

  LanRuntimeStatus get status => _status;
  Stream<LanRuntimeStatus> get statusStream => _statusCtrl.stream;

  /// 接收任务事件流：进度页订阅它在接收端显示发送过来的任务。
  Stream<LanIncomingEvent> get incomingEvents => _incomingCtrl.stream;

  String get deviceName => _settings?.deviceName ?? '';
  String get pairingCode => _settings?.pairingCode ?? '';

  String get platformName {
    if (Platform.isWindows) return 'windows';
    if (Platform.isAndroid) return 'android';
    return Platform.operatingSystem;
  }

  /// 在线设备流：先给当前快照，之后每次变化再给一份新列表。
  Stream<List<LanDevice>> watchDevices() async* {
    yield currentDevices;
    await for (final _ in _deviceChanges.stream) {
      yield currentDevices;
    }
  }

  @override
  List<LanDevice> get currentDevices =>
      _discovery?.currentDevices ?? const <LanDevice>[];

  @override
  Future<void> probeNow() async {
    await _discovery?.probeNow();
  }

  @override
  Future<LanDevice?> waitForDevice(
    String fingerprint, {
    Duration timeout = const Duration(seconds: 5),
    DateTime? newerThan,
  }) async {
    final discovery = _discovery;
    if (discovery == null) return null;
    return discovery.waitForDevice(
      fingerprint,
      timeout: timeout,
      newerThan: newerThan,
    );
  }

  Future<LanIdentity> ensureIdentity() {
    final existing = _identity;
    if (existing != null) return Future.value(existing);
    final pending = _identityFuture;
    if (pending != null) return pending;
    final completer = Completer<LanIdentity>();
    _identityFuture = completer.future;
    LanIdentity.loadOrCreate().then(
      (identity) {
        _identity = identity;
        _identityFuture = null;
        _emitStatus();
        if (!completer.isCompleted) completer.complete(identity);
      },
      onError: (Object error, StackTrace stack) {
        _identityFuture = null;
        if (!completer.isCompleted) completer.completeError(error, stack);
      },
    );
    return completer.future;
  }

  Future<void> start() {
    if (_started) return Future.value();
    final pending = _startFuture;
    if (pending != null) return pending;
    final future = _doStart();
    _startFuture = future;
    return future.whenComplete(() => _startFuture = null);
  }

  Future<void> _doStart() async {
    try {
      final settings = await _loadSettings();
      _settings = settings;
      final LanIdentity identity;
      try {
        identity = await ensureIdentity();
      } on Object catch (error, stack) {
        AppLogger.instance.exception('lan', 'identity.failed', error, stack);
        _error = '$error';
        _emitStatus();
        return;
      }
      if (settings.enabled) {
        try {
          await _startServer(identity, settings);
        } on Object catch (error, stack) {
          AppLogger.instance.exception(
            'lan',
            'server.startFailed',
            error,
            stack,
          );
          _error = '$error';
        }
      }
      final discovery = LanDiscovery(
        fingerprintProvider: () => _identity?.fingerprint ?? '',
        aliasProvider: () => _settings?.deviceName ?? '',
        platformProvider: () => platformName,
        portProvider: () => _server?.port ?? lanDefaultPort,
        advertiseProvider: () =>
            (_settings?.enabled ?? false) && (_server?.isRunning ?? false),
        clock: _clock,
      );
      _discovery = discovery;
      _discoverySub = discovery.changes.listen((_) {
        if (!_deviceChanges.isClosed) _deviceChanges.add(null);
      });
      await LanPlatform.acquireMulticastLock();
      await discovery.start();
      _started = true;
      await _syncForeground();
      _emitStatus();
    } on Object catch (error, stack) {
      AppLogger.instance.exception('lan', 'runtime.startFailed', error, stack);
      _error = '$error';
      _emitStatus();
    }
  }

  Future<void> _startServer(LanIdentity identity, LanSettings settings) async {
    try {
      await Directory(settings.receiveRoot).create(recursive: true);
    } on Object catch (error) {
      throw AppError(
        AppErrorCategory.permission,
        code: 'lan.receiveRoot.invalid',
        message: '接收根目录不可用：$error',
      );
    }
    final server =
        _server ??
        LanServer(
          identity: identity,
          pairingCodeProvider: () => _settings?.pairingCode ?? '',
          aliasProvider: () => _settings?.deviceName ?? '',
          platformProvider: () => platformName,
          receiveRootProvider: () => _settings?.receiveRoot ?? '',
          onIncomingEvent: (event) {
            if (!_incomingCtrl.isClosed) _incomingCtrl.add(event);
          },
          clock: _clock,
        );
    await server.start(preferredPort: lanDefaultPort);
    _server = server;
  }

  /// 设置页保存后调用：热应用名称 / 配对码 / 接收根目录 / 总开关。
  Future<void> reloadSettings() async {
    if (!_started) return;
    final previous = _settings;
    final LanSettings next;
    try {
      next = await _loadSettings();
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'lan',
        'settings.reloadFailed',
        error,
        stack,
      );
      return;
    }
    _settings = next;
    try {
      if (previous?.pairingCode != next.pairingCode) {
        _server?.invalidateSessions();
      }
      final serverRunning = _server?.isRunning ?? false;
      if (next.enabled) {
        if (!serverRunning) {
          final identity = _identity ?? await ensureIdentity();
          await _startServer(identity, next);
          _error = null;
        } else {
          try {
            await Directory(next.receiveRoot).create(recursive: true);
          } on Object catch (error) {
            _error = '$error';
          }
        }
      } else {
        if (serverRunning) await _server!.stop();
        _server?.invalidateSessions();
        _error = null;
      }
      await _discovery?.announceNow(probe: next.enabled);
    } on Object catch (error, stack) {
      AppLogger.instance.exception('lan', 'settings.applyFailed', error, stack);
      _error = '$error';
    }
    await _syncForeground();
    _emitStatus();
  }

  /// Android 上按「已启动 + 开关打开 + 接收服务在监听」同步前台服务；
  /// 其它平台该类是 no-op。关闭开关/启动失败时确保停掉服务与通知。
  Future<void> _syncForeground() async {
    final active =
        _started &&
        (_settings?.enabled ?? false) &&
        (_server?.isRunning ?? false);
    if (active) {
      await _foreground.start();
    } else {
      await _foreground.stop();
    }
  }

  Future<void> stop() async {
    await _discoverySub?.cancel();
    _discoverySub = null;
    await _discovery?.stop();
    _discovery = null;
    await _server?.stop();
    await LanPlatform.releaseMulticastLock();
    _started = false;
    await _syncForeground();
    _emitStatus();
  }

  void _emitStatus() {
    _status = LanRuntimeStatus(
      listening: _server?.isRunning ?? false,
      port: _server?.port ?? 0,
      fingerprint: _identity?.fingerprint ?? '',
      error: _error,
    );
    if (!_statusCtrl.isClosed) _statusCtrl.add(_status);
  }
}
