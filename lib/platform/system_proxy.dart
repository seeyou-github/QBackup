import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../core/logging/app_logger.dart';

/// Windows「Internet 选项」里的代理配置快照。
///
/// 只做「读 + 翻译」：把系统代理翻成 [HttpClient.findProxy] 认识的
/// `DIRECT` / `PROXY host:port`，不参与任何业务判断。
///
/// 语义与 Windows 一致：
/// - `ProxyEnable=0` 时视为不开代理（PAC 只记录在 [autoConfigUrl] 里）；
/// - [server] 可能是全局 `host:port`，也可能是分协议
///   `http=h:p;https=h:p;socks=h:p`；
/// - [bypass] 是 `ProxyOverride`，支持 `<local>` 与 `*` 通配，分号分隔。
class SystemProxy {
  const SystemProxy({
    this.enabled = false,
    this.server,
    this.bypass,
    this.autoConfigUrl,
  });

  /// 没有代理。
  static const disabled = SystemProxy();

  final bool enabled;

  /// `ProxyServer` 原文。
  final String? server;

  /// `ProxyOverride` 原文。
  final String? bypass;

  /// `AutoConfigURL`（PAC）。Dart 不会执行 PAC 脚本，只能提示用户。
  final String? autoConfigUrl;

  /// 是否有一个真正能用上的 HTTP(S) 代理。
  ///
  /// 只有 socks 条目时不算：`HttpClient.findProxy` 只认 `PROXY`/`DIRECT`。
  bool get active =>
      enabled && (endpointFor('http') != null || endpointFor('https') != null);

  /// 展示用的端点（`127.0.0.1:7890`）。
  String? get endpoint => endpointFor('http') ?? endpointFor('https');

  /// 某个 scheme 该走的代理端点；[server] 里没有对应条目时退回 http/https。
  String? endpointFor(String scheme) {
    final raw = server?.trim();
    if (raw == null || raw.isEmpty) return null;
    if (!raw.contains('=')) return raw;
    final entries = <String, String>{};
    for (final part in raw.split(';')) {
      final index = part.indexOf('=');
      if (index <= 0) continue;
      final key = part.substring(0, index).trim().toLowerCase();
      final value = part.substring(index + 1).trim();
      if (key.isEmpty || value.isEmpty) continue;
      entries[key] = value;
    }
    if (entries.isEmpty) return null;
    final normalized = scheme.toLowerCase();
    return entries[normalized] ?? entries['http'] ?? entries['https'];
  }

  /// [HttpClient.findProxy] 的返回值（PAC 风格）。
  String findProxyFor(Uri uri) {
    if (!enabled) return 'DIRECT';
    final target = endpointFor(uri.scheme);
    if (target == null) return 'DIRECT';
    // 本机地址永远直连：代理进程通常访问不到 127.0.0.1，送过去只会失败
    // （本地测试服务器、同机 WebDAV 都属于这种）。
    if (_isLoopback(uri.host)) return 'DIRECT';
    if (isBypassed(uri.host)) return 'DIRECT';
    return 'PROXY $target';
  }

  static bool _isLoopback(String host) {
    final name = host.toLowerCase();
    if (name == 'localhost' || name == '::1' || name == '[::1]') return true;
    return _ipv4Loopback.hasMatch(name);
  }

  static final _ipv4Loopback = RegExp(r'^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$');

  /// 命中 `ProxyOverride` 规则就直连。
  bool isBypassed(String host) {
    final raw = bypass?.trim();
    if (raw == null || raw.isEmpty) return false;
    final name = host.toLowerCase();
    for (final item in raw.split(';')) {
      final rule = item.trim().toLowerCase();
      if (rule.isEmpty) continue;
      if (rule == '<local>') {
        // Windows 把「不带点的主机名」当本地地址。
        if (!name.contains('.')) return true;
        continue;
      }
      if (rule == '*') return true;
      if (rule.contains('*')) {
        final pattern = '^${RegExp.escape(rule).replaceAll(r'\*', '.*')}\$';
        if (RegExp(pattern).hasMatch(name)) return true;
        continue;
      }
      if (name == rule) return true;
    }
    return false;
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'server': server,
    'bypass': bypass,
    'autoConfigUrl': autoConfigUrl,
  };

  @override
  String toString() =>
      'SystemProxy(enabled: $enabled, server: $server, '
      'bypass: $bypass, pac: $autoConfigUrl)';
}

/// 系统代理读取器。
///
/// [HttpClient.findProxy] 是同步回调、每个请求都会问一次，所以这里只能是
/// 同步读：Windows 上走注册表 FFI（亚毫秒级），再用一层短缓存挡住同一批
/// 并发请求。非 Windows 平台一律返回「没有代理」。
class SystemProxyReader {
  SystemProxyReader({
    SystemProxy Function()? readPlatform,
    this.cacheTtl = const Duration(seconds: 1),
    DateTime Function()? now,
  }) : _readPlatform = readPlatform ?? _readWindowsOrNone,
       _now = now ?? DateTime.now;

  static const _settingsKey =
      r'Software\Microsoft\Windows\CurrentVersion\Internet Settings';

  final SystemProxy Function() _readPlatform;
  final Duration cacheTtl;
  final DateTime Function() _now;

  SystemProxy? _cached;
  DateTime? _cachedAt;
  bool _warned = false;

  /// 读当前系统代理；[refresh] 为真时跳过缓存（设置页点「重新检测」用）。
  SystemProxy read({bool refresh = false}) {
    final at = _cachedAt;
    final cached = _cached;
    if (!refresh && cached != null && at != null) {
      if (_now().difference(at) < cacheTtl) return cached;
    }
    SystemProxy value;
    try {
      value = _readPlatform();
    } on Object catch (error) {
      // 读失败退回直连：网络不该因为一个读不到的注册表值就整个不可用。
      if (!_warned) {
        _warned = true;
        AppLogger.instance.warn('net', 'proxy.readFailed', {
          'message': '$error',
        });
      }
      value = SystemProxy.disabled;
    }
    _cached = value;
    _cachedAt = _now();
    return value;
  }

  void invalidate() {
    _cached = null;
    _cachedAt = null;
  }

  /// 注册表读取；任何一步失败都按「没有代理」处理。
  static SystemProxy _readWindowsOrNone() {
    if (!Platform.isWindows) return SystemProxy.disabled;
    final enable = _WindowsRegistry.dword(_settingsKey, 'ProxyEnable') ?? 0;
    final server = _WindowsRegistry.string(_settingsKey, 'ProxyServer');
    final bypass = _WindowsRegistry.string(_settingsKey, 'ProxyOverride');
    final pac = _WindowsRegistry.string(_settingsKey, 'AutoConfigURL');
    final serverText = server?.trim() ?? '';
    final bypassText = bypass?.trim() ?? '';
    final pacText = pac?.trim() ?? '';
    return SystemProxy(
      enabled: enable != 0 && serverText.isNotEmpty,
      server: serverText.isEmpty ? null : serverText,
      bypass: bypassText.isEmpty ? null : bypassText,
      autoConfigUrl: pacText.isEmpty ? null : pacText,
    );
  }
}

/// 建一个按系统代理走（可关）的 HttpClient。
///
/// [useSystemProxy] 在**每个请求**时现读：用户在设置里关掉开关，正在跑的
/// 传输也会立刻改走直连，不用重启应用、也不用重建已经缓存的客户端。
HttpClient createHttpClient({
  bool Function()? useSystemProxy,
  SystemProxyReader? reader,
}) {
  final client = HttpClient();
  final proxyReader = reader ?? SystemProxyReader();
  // 代理结果变化时记一条：大文件传到一半代理切换/失效是连接被重置的常见原因，
  // 日志里能直接对上时间点。同一个值不重复记，避免每个请求刷一行。
  String? lastProxy;
  client.findProxy = (uri) {
    try {
      final String resolved;
      if (!(useSystemProxy?.call() ?? true)) {
        resolved = 'DIRECT';
      } else {
        resolved = proxyReader.read().findProxyFor(uri);
      }
      if (resolved != lastProxy) {
        lastProxy = resolved;
        AppLogger.instance.debug('net', 'proxy.changed', {
          'host': uri.host,
          'proxy': resolved,
        });
      }
      return resolved;
    } on Object catch (error) {
      // findProxy 抛异常会让请求直接失败；宁可直连。
      AppLogger.instance.warn('net', 'proxy.readFailed', {
        'host': uri.host,
        'message': '$error',
      });
      return 'DIRECT';
    }
  };
  return client;
}

/// 注册表读取：只用到 `RegGetValueW`，够读 DWORD 与字符串。
class _WindowsRegistry {
  static const _hkeyCurrentUser = 0x80000001;
  static const _rrfRtRegSz = 0x00000002;
  static const _rrfRtRegDword = 0x00000010;

  static _RegGetValueDart? _looked;

  static _RegGetValueDart? get _read {
    if (_looked != null) return _looked;
    if (!Platform.isWindows) return null;
    try {
      final library = DynamicLibrary.open('advapi32.dll');
      _looked = library.lookupFunction<_RegGetValueNative, _RegGetValueDart>(
        'RegGetValueW',
      );
    } on Object {
      _looked = null;
    }
    return _looked;
  }

  static int? dword(String subKey, String name) {
    final read = _read;
    if (read == null) return null;
    final sub = subKey.toNativeUtf16();
    final value = name.toNativeUtf16();
    final size = calloc<Uint32>()..value = 4;
    final buffer = calloc<Uint32>();
    try {
      final result = read(
        _hkeyCurrentUser,
        sub,
        value,
        _rrfRtRegDword,
        nullptr,
        buffer.cast<Void>(),
        size,
      );
      return result == 0 ? buffer.value : null;
    } finally {
      calloc.free(sub);
      calloc.free(value);
      calloc.free(size);
      calloc.free(buffer);
    }
  }

  static String? string(String subKey, String name) {
    final read = _read;
    if (read == null) return null;
    final sub = subKey.toNativeUtf16();
    final value = name.toNativeUtf16();
    final size = calloc<Uint32>();
    try {
      // 先问长度（成功时返回 ERROR_SUCCESS，但那只说明「值存在」）。
      var result = read(
        _hkeyCurrentUser,
        sub,
        value,
        _rrfRtRegSz,
        nullptr,
        nullptr,
        size,
      );
      if (result != 0 || size.value == 0) return null;
      // RegGetValueW 给的是字节数（含结尾的 \0）；按 code unit 分配够用还多点余量。
      final buffer = calloc<Uint16>(size.value ~/ 2 + 1);
      try {
        result = read(
          _hkeyCurrentUser,
          sub,
          value,
          _rrfRtRegSz,
          nullptr,
          buffer.cast<Void>(),
          size,
        );
        if (result != 0) return null;
        return buffer.cast<Utf16>().toDartString();
      } finally {
        calloc.free(buffer);
      }
    } finally {
      calloc.free(sub);
      calloc.free(value);
      calloc.free(size);
    }
  }
}

typedef _RegGetValueNative = Int32 Function(
  IntPtr hkey,
  Pointer<Utf16> subKey,
  Pointer<Utf16> value,
  Uint32 flags,
  Pointer<Uint32> type,
  Pointer<Void> data,
  Pointer<Uint32> dataSize,
);

typedef _RegGetValueDart = int Function(
  int hkey,
  Pointer<Utf16> subKey,
  Pointer<Utf16> value,
  int flags,
  Pointer<Uint32> type,
  Pointer<Void> data,
  Pointer<Uint32> dataSize,
);
