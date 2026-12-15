import 'dart:convert';

import '../../domain/models/remote_storage_quota.dart';

/// TeraCloud（InfiniCLOUD）的专用容量查询。
///
/// 参考官方可用的脚本：从 WebDAV 地址取节点域名，调用
/// `https://<节点>/v2/api/ba/dataset/(capacity)`，用同一账号做 Basic 认证并
/// 带固定 API Key；返回 JSON 里 `dataset.__ROOT__` 的 `quota`（总容量）与
/// `used`（已用）就是磁盘配额。
///
/// **只适用于 TeraCloud 域名**：其它 WebDAV 服务端没有这个接口，不能拿这套
/// 方法去探测，否则既拿不到数据又白费一次请求。
class TeraCloudQuota {
  const TeraCloudQuota._();

  /// TeraCloud 官方客户端使用的 API Key（与参考脚本一致）。
  static const apiKey = 'FEF5078EA41D182EEF89A21E034BD680';

  /// 容量查询接口路径（保留字面括号，不要编码成 %28/%29）。
  static const apiPath = '/v2/api/ba/dataset/(capacity)';

  /// WebDAV 地址的 host 是否属于 TeraCloud。
  static bool supportsHost(String host) {
    final lower = host.trim().toLowerCase();
    if (lower.isEmpty) return false;
    return lower == 'teracloud.jp' || lower.endsWith('.teracloud.jp');
  }

  /// 由 WebDAV 基地址推导容量查询地址：`https://<节点>/v2/api/ba/dataset/(capacity)`。
  static Uri endpointFor(Uri webdavBase) =>
      Uri.parse('https://${webdavBase.host}$apiPath');

  /// 解析容量接口返回的 JSON；结构不对、`result != 0`、容量无效时返回 null。
  static RemoteStorageQuota? parse(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    final result = decoded['result'];
    if (result != 0 && result != '0') return null;
    final dataset = decoded['dataset'];
    if (dataset is! Map) return null;
    final root = dataset['__ROOT__'];
    if (root is! Map) return null;
    final quota = _intOf(root['quota']);
    final used = _intOf(root['used']);
    if (quota == null || used == null) return null;
    if (quota <= 0 || used < 0) return null;
    return RemoteStorageQuota(totalBytes: quota, usedBytes: used);
  }

  static int? _intOf(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }
}
