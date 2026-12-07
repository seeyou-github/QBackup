import '../../core/security/local_field_codec.dart';
import 'remote_config.dart';

/// WebDAV 远端的配置。
///
/// 口令有两处来源，读取顺序见 [WebDavRemoteService] 的建连逻辑：
/// - [passwordSealed]：密文，随 config_json 和备份包一起走，换机器还原后仍可用
///   （优先用这份）；
/// - [passwordRef]：`webdav:<remoteId>` 形式的键，对应口令存在
///   `AppData/config/credentials.json`（同样密封），配置里没有密文时兜底。
class WebDavRemoteConfig {
  const WebDavRemoteConfig({
    required this.url,
    this.vendor,
    this.username = '',
    this.passwordRef = '',
    this.passwordSealed = '',
    this.insecureTls = false,
    this.allowInsecureHttp = false,
  });

  final String url;
  final String? vendor;
  final String username;

  /// 口令引用键（历史字段，见类文档）。
  final String passwordRef;

  /// 口令密文，`qb1:` 前缀；空串表示没存过。原样落库、原样进备份包。
  final String passwordSealed;
  final bool insecureTls;
  final bool allowInsecureHttp;

  /// 解密后的口令（只在内存里）；没存过密文时为空，调用方应回退到 [passwordRef]。
  String get password => unsealField(passwordSealed);

  /// 带上新密文的一份副本；[sealed] 由 `sealField` 产出。
  WebDavRemoteConfig withSealedPassword(String sealed) => WebDavRemoteConfig(
    url: url,
    vendor: vendor,
    username: username,
    passwordRef: passwordRef,
    passwordSealed: sealed,
    insecureTls: insecureTls,
    allowInsecureHttp: allowInsecureHttp,
  );

  factory WebDavRemoteConfig.fromJson(Map<String, dynamic> json) =>
      WebDavRemoteConfig(
        url: json['url'] as String? ?? '',
        vendor: json['vendor'] as String?,
        username: json['username'] as String? ?? '',
        passwordRef: json['passwordRef'] as String? ?? '',
        passwordSealed: json['password'] as String? ?? '',
        insecureTls: json['insecureTls'] as bool? ?? false,
        allowInsecureHttp: json['allowInsecureHttp'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
    'url': url,
    if (vendor != null) 'vendor': vendor,
    'username': username,
    'passwordRef': passwordRef,
    // 只在有密文时出现：老配置序列化后仍是原来的样子，不用无谓地改库。
    if (passwordSealed.isNotEmpty) 'password': passwordSealed,
    'insecureTls': insecureTls,
    'allowInsecureHttp': allowInsecureHttp,
  };
}

/// 局域网远端的非敏感配置；凭据由配对密钥派生的会话保护。
class LanRemoteConfig {
  const LanRemoteConfig({
    required this.fingerprint,
    required this.alias,
    this.host,
    this.port,
    this.trusted = false,
  });

  final String fingerprint;
  final String alias;
  final String? host;
  final int? port;
  final bool trusted;

  factory LanRemoteConfig.fromJson(Map<String, dynamic> json) =>
      LanRemoteConfig(
        fingerprint: json['fingerprint'] as String? ?? '',
        alias: json['alias'] as String? ?? '',
        host: json['host'] as String?,
        port: json['port'] as int?,
        trusted: json['trusted'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
    'fingerprint': fingerprint,
    'alias': alias,
    if (host != null) 'host': host,
    if (port != null) 'port': port,
    'trusted': trusted,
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

  /// 换上一份新的 WebDAV 口令密文（其它字段原样保留）。
  RemoteConfig withWebDavPasswordSealed(String sealed) => RemoteConfig(
    id: id,
    name: name,
    kind: kind,
    webdav: webdav?.withSealedPassword(sealed),
    lan: lan,
    local: local,
  );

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
