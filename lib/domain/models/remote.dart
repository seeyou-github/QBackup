import '../../core/security/local_field_codec.dart';
import 'remote_config.dart';

/// WebDAV 远端的配置。
///
/// 口令只存一份：[passwordSealed]，密封后随 `config_json` 和备份包一起走，
/// 换机器还原后仍可用。没有单独的凭据文件——整个配置就是唯一来源。
class WebDavRemoteConfig {
  const WebDavRemoteConfig({
    required this.url,
    this.vendor,
    this.username = '',
    this.passwordSealed = '',
    this.insecureTls = false,
    this.allowInsecureHttp = false,
  });

  final String url;
  final String? vendor;
  final String username;

  /// 口令密文，`qb1:` 前缀；空串表示没存过。原样落库、原样进备份包。
  final String passwordSealed;
  final bool insecureTls;
  final bool allowInsecureHttp;

  /// 解密后的口令（只在内存里）；没存过密文时为空。
  String get password => unsealField(passwordSealed);

  factory WebDavRemoteConfig.fromJson(Map<String, dynamic> json) =>
      WebDavRemoteConfig(
        url: json['url'] as String? ?? '',
        vendor: json['vendor'] as String?,
        username: json['username'] as String? ?? '',
        passwordSealed: json['password'] as String? ?? '',
        insecureTls: json['insecureTls'] as bool? ?? false,
        allowInsecureHttp: json['allowInsecureHttp'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
    'url': url,
    if (vendor != null) 'vendor': vendor,
    'username': username,
    // 只在有密文时出现：没设口令的远端序列化后不凭空多一个空字段。
    if (passwordSealed.isNotEmpty) 'password': passwordSealed,
    'insecureTls': insecureTls,
    'allowInsecureHttp': allowInsecureHttp,
  };
}

/// 局域网远端的配置。
///
/// [fingerprint] 是接收端自签证书的 SHA-256 指纹，是设备的永久身份；[host] /
/// [port] 只是上次成功通信时用的地址，IP 变了由端点解析器重新发现后写回。
/// [pairingCodeSealed] 是接收端配对码的密文（`qb1:` 前缀），与 WebDAV 口令
/// 同样的密封与备份策略；明文只在内存里解出用于挑战-应答，不进日志。
class LanRemoteConfig {
  const LanRemoteConfig({
    required this.fingerprint,
    required this.alias,
    this.host,
    this.port,
    this.trusted = false,
    this.protocol = 1,
    this.pairingCodeSealed = '',
  });

  final String fingerprint;

  /// 接收端最近一次公告的实时名称（仅展示/排查用，不参与快照身份）。
  final String alias;
  final String? host;
  final int? port;
  final bool trusted;
  final int protocol;
  final String pairingCodeSealed;

  /// 解密后的配对码（只在内存里）；没存过密文时为空。
  String get pairingCode => unsealField(pairingCodeSealed);

  bool get hasPairingCode => pairingCode.trim().isNotEmpty;

  LanRemoteConfig copyWith({
    String? fingerprint,
    String? alias,
    String? host,
    int? port,
    bool? trusted,
    int? protocol,
    String? pairingCodeSealed,
  }) => LanRemoteConfig(
    fingerprint: fingerprint ?? this.fingerprint,
    alias: alias ?? this.alias,
    host: host ?? this.host,
    port: port ?? this.port,
    trusted: trusted ?? this.trusted,
    protocol: protocol ?? this.protocol,
    pairingCodeSealed: pairingCodeSealed ?? this.pairingCodeSealed,
  );

  factory LanRemoteConfig.fromJson(Map<String, dynamic> json) =>
      LanRemoteConfig(
        fingerprint: json['fingerprint'] as String? ?? '',
        alias: json['alias'] as String? ?? '',
        host: json['host'] as String?,
        port: (json['port'] as num?)?.toInt(),
        trusted: json['trusted'] as bool? ?? false,
        protocol: (json['protocol'] as num?)?.toInt() ?? 1,
        pairingCodeSealed: json['pairingCodeSealed'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
    'fingerprint': fingerprint,
    'alias': alias,
    if (host != null) 'host': host,
    if (port != null) 'port': port,
    'trusted': trusted,
    if (protocol != 1) 'protocol': protocol,
    if (pairingCodeSealed.isNotEmpty) 'pairingCodeSealed': pairingCodeSealed,
  };
}

/// 本机文件夹目标的配置：只有一个根目录。
///
/// 不落 Remotes 表（「本地设备」是内置的，不需要用户添加），由任务里的
/// [LocalTarget.path] 现场合成一份传给 [LocalRemoteService]。
class LocalRemoteConfig {
  const LocalRemoteConfig({required this.rootPath});

  final String rootPath;

  factory LocalRemoteConfig.fromJson(Map<String, dynamic> json) =>
      LocalRemoteConfig(rootPath: json['rootPath'] as String? ?? '');

  Map<String, dynamic> toJson() => {'rootPath': rootPath};
}

/// Remotes 表实体（设计文档 §5.3）。
class RemoteConfig {
  const RemoteConfig({
    required this.id,
    required this.name,
    required this.kind,
    this.webdav,
    this.lan,
    this.local,
  });

  final String id;
  final String name;
  final RemoteKind kind;
  final WebDavRemoteConfig? webdav;
  final LanRemoteConfig? lan;
  final LocalRemoteConfig? local;

  factory RemoteConfig.fromJson(Map<String, dynamic> json) => RemoteConfig(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    kind: _enumByName(
      RemoteKind.values,
      json['kind'] as String?,
      RemoteKind.webdav,
    ),
    webdav: json['webdav'] is Map
        ? WebDavRemoteConfig.fromJson(_mapOf(json['webdav']))
        : null,
    lan: json['lan'] is Map
        ? LanRemoteConfig.fromJson(_mapOf(json['lan']))
        : null,
    local: json['local'] is Map
        ? LocalRemoteConfig.fromJson(_mapOf(json['local']))
        : null,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    if (webdav != null) 'webdav': webdav!.toJson(),
    if (lan != null) 'lan': lan!.toJson(),
    if (local != null) 'local': local!.toJson(),
  };

  /// Remotes.config_json 只保存非敏感子对象。
  Map<String, dynamic> toConfigJson() => {
    if (webdav != null) 'webdav': webdav!.toJson(),
    if (lan != null) 'lan': lan!.toJson(),
    if (local != null) 'local': local!.toJson(),
  };

  List<String> validate() {
    final errors = <String>[];
    if (id.trim().isEmpty) errors.add('remote.id.empty');
    if (name.trim().isEmpty) errors.add('remote.name.empty');

    switch (kind) {
      case RemoteKind.webdav:
        final webdav = this.webdav;
        if (webdav == null) {
          errors.add('remote.webdav.missing');
        } else if (!_isHttpUrl(webdav.url)) {
          errors.add('remote.webdav.url.invalid');
        }
      case RemoteKind.lan:
        final lan = this.lan;
        if (lan == null) {
          errors.add('remote.lan.missing');
        } else if (lan.fingerprint.trim().isEmpty) {
          errors.add('remote.lan.fingerprint.empty');
        }
      case RemoteKind.local:
        final local = this.local;
        if (local == null) {
          errors.add('remote.local.missing');
        } else if (local.rootPath.trim().isEmpty) {
          errors.add('remote.local.rootPath.empty');
        }
    }
    return errors;
  }

  static bool _isHttpUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }
}

Map<String, dynamic> _mapOf(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};

T _enumByName<T extends Enum>(List<T> values, String? name, T fallback) {
  if (name == null) return fallback;
  for (final value in values) {
    if (value.name == name) return value;
  }
  throw FormatException('Unknown enum value: $name');
}
