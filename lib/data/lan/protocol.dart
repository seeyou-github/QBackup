import 'dart:convert';

import '../../core/errors/app_error.dart';

/// 局域网协议标识与参数（Backup LAN v1）。
const String lanAppId = 'backup';
const int lanProtocolVersion = 1;
const int lanDefaultPort = 53317;
const String lanMulticastGroup = '224.0.0.167';
const int lanDiscoveryPort = 53317;
const String lanApiPrefix = '/api/qbackup/v1';

/// 接收端共享根目录下的内部临时目录名：不出现在列表里，也禁止客户端指定。
const String lanTempDirName = '.qbackup-tmp';

const Duration lanAnnounceInterval = Duration(seconds: 5);
const Duration lanDeviceTtl = Duration(seconds: 15);
const Duration lanSessionTtl = Duration(hours: 24);
const Duration lanPairChallengeTtl = Duration(seconds: 60);

// ---------------------------------------------------------------------------
// 错误码
// ---------------------------------------------------------------------------

const String lanErrDeviceNotFound = 'lan.device.notFound';
const String lanErrIdentityChanged = 'lan.device.identityChanged';
const String lanErrPairingInvalid = 'lan.pairing.invalid';
const String lanErrPairingLocked = 'lan.pairing.locked';
const String lanErrPairingCodeMissing = 'lan.pairingCode.missing';
const String lanErrTokenInvalid = 'lan.token.invalid';
const String lanErrTlsFingerprintMismatch = 'lan.tls.fingerprintMismatch';
const String lanErrTlsFailed = 'lan.tls.failed';
const String lanErrProtocolUnsupported = 'lan.protocol.unsupported';
const String lanErrPathOutsideRoot = 'lan.path.outsideRoot';
const String lanErrPathNotFound = 'lan.path.notFound';
const String lanErrPathConflict = 'lan.path.conflict';
const String lanErrTargetBusy = 'lan.target.busy';
const String lanErrUploadOffset = 'lan.upload.offset';
const String lanErrUploadIncomplete = 'lan.upload.incomplete';
const String lanErrUploadNotFound = 'lan.upload.notFound';
const String lanErrVerifyMismatch = 'lan.verify.md5Mismatch';
const String lanErrDiskFull = 'lan.disk.full';
const String lanErrPermission = 'lan.permission';
const String lanErrServerUnavailable = 'lan.server.unavailable';
const String lanErrNetworkFailed = 'lan.network.failed';
const String lanErrRequestFailed = 'lan.request.failed';
const String lanErrRequestInvalid = 'lan.request.invalid';
const String lanErrNotFound = 'lan.notFound';

/// 给用户看的默认说明（界面按 `code` 映射本地化文案，这里用于错误详情/日志）。
String lanDefaultErrorMessage(String code) => switch (code) {
  lanErrDeviceNotFound => '未找到局域网设备，请确认接收端已打开本应用并允许局域网连接',
  lanErrIdentityChanged => '发现同名设备，但设备身份已变化（可能重装或更换设备）',
  lanErrPairingInvalid || lanErrTokenInvalid => '接收端配对码不正确，或接收端已重新生成配对码',
  lanErrPairingLocked => '配对尝试次数过多，请稍后再试',
  lanErrPairingCodeMissing => '任务缺少接收端配对码，请到任务编辑里填写',
  lanErrTlsFingerprintMismatch => '设备证书与记录不一致，已停止连接',
  lanErrProtocolUnsupported => '接收端版本与本机不兼容，请两台设备都更新到最新版本',
  lanErrPathOutsideRoot => '目标路径不合法（超出接收端共享目录）',
  lanErrPathNotFound => '接收端不存在该文件夹或文件',
  lanErrPathConflict => '接收端目标路径冲突（同名文件夹/文件类型不符）',
  lanErrTargetBusy => '接收端文件夹正在被其它任务写入，请稍后重试',
  lanErrUploadOffset => '续传位置不一致',
  lanErrUploadIncomplete => '上传未完成，文件大小不一致',
  lanErrUploadNotFound => '上传会话不存在或已过期',
  lanErrVerifyMismatch => '文件 MD5 校验未通过',
  lanErrDiskFull => '接收端存储空间不足',
  lanErrPermission => '接收端没有写入权限',
  lanErrServerUnavailable => '接收端服务异常',
  lanErrNetworkFailed => '局域网连接失败或超时',
  lanErrRequestInvalid => '请求无效',
  _ => '',
};

/// 把服务端错误响应映射成统一的 [AppError]。
///
/// 响应体形如 `{"error":{"code":"lan.xxx","message":"...","retryAfter":30}}`；
/// 只有已知的错误码才按表映射，未知一律按服务端异常处理。
AppError lanErrorFromResponse(int status, Map<String, dynamic>? body) {
  String? code;
  String? message;
  int? retryAfter;
  final raw = body?['error'];
  if (raw is Map) {
    code = raw['code'] as String?;
    message = raw['message'] as String?;
    retryAfter = (raw['retryAfter'] as num?)?.toInt();
  }
  final effective = code ?? _fallbackCodeForStatus(status);
  final category = switch (effective) {
    lanErrPairingInvalid ||
    lanErrTokenInvalid ||
    lanErrPairingLocked => AppErrorCategory.auth,
    lanErrPairingCodeMissing ||
    lanErrProtocolUnsupported ||
    lanErrPathOutsideRoot ||
    lanErrPathNotFound ||
    lanErrPathConflict ||
    lanErrUploadNotFound => AppErrorCategory.config,
    lanErrTargetBusy || lanErrUploadOffset => AppErrorCategory.conflict,
    lanErrUploadIncomplete ||
    lanErrVerifyMismatch => AppErrorCategory.integrity,
    lanErrDiskFull => AppErrorCategory.disk,
    lanErrPermission => AppErrorCategory.permission,
    lanErrTlsFingerprintMismatch || lanErrTlsFailed => AppErrorCategory.tls,
    lanErrNetworkFailed => AppErrorCategory.network,
    lanErrServerUnavailable => AppErrorCategory.server,
    _ =>
      status == 429
          ? AppErrorCategory.server
          : status >= 500
          ? AppErrorCategory.server
          : AppErrorCategory.config,
  };
  final detail = (message ?? '').trim();
  final fallback = lanDefaultErrorMessage(effective);
  final composed = detail.isNotEmpty && detail != effective ? detail : fallback;
  return AppError(
    category,
    code: effective,
    message: composed.isEmpty ? null : composed,
    retryAfter: retryAfter != null && retryAfter > 0
        ? Duration(seconds: retryAfter)
        : null,
  );
}

String _fallbackCodeForStatus(int status) => switch (status) {
  401 => lanErrTokenInvalid,
  404 => lanErrPathNotFound,
  409 => lanErrTargetBusy,
  429 => lanErrPairingLocked,
  507 => lanErrDiskFull,
  >= 500 => lanErrServerUnavailable,
  _ => lanErrRequestFailed,
};

// ---------------------------------------------------------------------------
// UDP 发现报文
// ---------------------------------------------------------------------------

/// UDP 发现报文（JSON）：公告 announce / 探测 probe / 下线 goodbye。
class LanDiscoveryPacket {
  const LanDiscoveryPacket({
    required this.type,
    required this.fingerprint,
    required this.alias,
    required this.platform,
    required this.port,
    this.protocol = lanProtocolVersion,
  });

  static const String typeAnnounce = 'announce';
  static const String typeProbe = 'probe';
  static const String typeGoodbye = 'goodbye';
  static const Set<String> _types = {typeAnnounce, typeProbe, typeGoodbye};

  final String type;
  final String fingerprint;
  final String alias;
  final String platform;
  final int port;
  final int protocol;

  Map<String, dynamic> toJson() => {
    'app': lanAppId,
    'protocol': protocol,
    'type': type,
    'fingerprint': fingerprint,
    'alias': alias,
    'platform': platform,
    'port': port,
  };

  List<int> encode() => utf8.encode(jsonEncode(toJson()));

  /// 解析并校验；不是本应用的报文、版本不符或字段非法时返回 null。
  static LanDiscoveryPacket? tryParse(List<int> data) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(data));
    } on Object {
      return null;
    }
    if (decoded is! Map) return null;
    final map = decoded.cast<String, dynamic>();
    if (map['app'] != lanAppId) return null;
    final protocol = (map['protocol'] as num?)?.toInt();
    if (protocol != lanProtocolVersion) return null;
    final type = map['type'];
    if (type is! String || !_types.contains(type)) return null;
    final fingerprint = map['fingerprint'];
    if (fingerprint is! String || fingerprint.trim().isEmpty) return null;
    final port = (map['port'] as num?)?.toInt();
    if (port == null || port <= 0 || port > 65535) return null;
    final rawAlias = map['alias'];
    final alias = rawAlias is String && rawAlias.trim().isNotEmpty
        ? rawAlias.trim()
        : '局域网设备';
    final rawPlatform = map['platform'];
    final platform = rawPlatform is String && rawPlatform.trim().isNotEmpty
        ? rawPlatform.trim()
        : 'unknown';
    return LanDiscoveryPacket(
      type: type,
      fingerprint: fingerprint.trim(),
      alias: alias,
      platform: platform,
      port: port,
      protocol: protocol!,
    );
  }
}
