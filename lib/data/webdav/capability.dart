import 'package:xml/xml.dart';

import '../../domain/models/remote_capabilities.dart';

/// WebDAV 能力探测（设计文档 §6.4）。
///
/// 只做解析：输入是 `OPTIONS` 的 `Allow`/`DAV`/`Server` 头与根目录
/// `PROPFIND` 的原始 XML，输出 [RemoteCapabilities]。不发请求，便于用
/// fixtures 覆盖 Nextcloud / ownCloud / 坚果云 / mod_dav 等服务器差异。
class CapabilityProbe {
  const CapabilityProbe._();

  /// `Nextcloud/27.1.4 (Apache)`、`owncloud/10.11`、`Nextcloud 28.0.1` 等写法。
  static final RegExp _versionPattern = RegExp(
    r'(nextcloud|owncloud)[/\s]+v?(\d+(?:\.\d+)*)',
    caseSensitive: false,
  );

  static RemoteCapabilities parse({
    String allow = '',
    String dav = '',
    String server = '',
    String rootXml = '',
    int chunkThresholdBytes = defaultChunkThresholdBytes,
  }) {
    final methods = _splitHeader(allow).map((m) => m.toUpperCase()).toSet();
    final davClasses = _splitHeader(dav);
    final lowerServer = server.toLowerCase();

    final davBasedChunking = davClasses.any(
      (davClass) => davClass.toLowerCase() == 'extended-mkcol',
    );
    final serverBasedChunking =
        lowerServer.contains('nextcloud') || lowerServer.contains('owncloud');

    final document = _tryParse(rootXml);
    final ocChecksum = document != null && _hasChecksums(document);
    final quotaAvailable = document == null
        ? null
        : _quota(document, 'quota-available-bytes');
    final quotaUsed = document == null
        ? null
        : _quota(document, 'quota-used-bytes');

    return RemoteCapabilities(
      ocChecksum: ocChecksum,
      nextcloudChunking: davBasedChunking || serverBasedChunking,
      // 只有「一个写方法都没有」才算只读。
      //
      // 早先要求 Allow 同时含 PUT 与 MKCOL，实测不成立：TeraCloud 根目录
      // 回的是 `OPTIONS,GET,HEAD,POST,DELETE,TRACE,PROPFIND,PROPPATCH,
      // COPY,MOVE,LOCK,UNLOCK` —— 没有 PUT/MKCOL，但子目录完全可写。
      // Allow 是**针对该资源**的方法集，根目录只读不代表子目录只读；
      // 拿它否定写权限会把可写服务器在界面上标成只读。
      canWrite: methods.isEmpty || methods.any(_writeMethods.contains),
      davClasses: davClasses,
      server: server,
      nextcloudVersion: _versionOf(server),
      quotaAvailableBytes: quotaAvailable,
      quotaUsedBytes: quotaUsed,
      chunkThresholdBytes: chunkThresholdBytes,
    );
  }

  static List<String> _splitHeader(String value) => value
      .split(',')
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList();

  /// 能证明「这个资源可写」的方法。LOCK/UNLOCK/POST 不算：它们不落数据。
  static const _writeMethods = {
    'PUT',
    'MKCOL',
    'DELETE',
    'MOVE',
    'COPY',
    'PROPPATCH',
  };

  static String? _versionOf(String server) {
    final match = _versionPattern.firstMatch(server);
    if (match == null) return null;
    return match.group(2);
  }

  static XmlDocument? _tryParse(String xml) {
    if (xml.trim().isEmpty) return null;
    try {
      return XmlDocument.parse(xml);
    } on XmlException {
      // 属性探测失败不阻断连接测试；按最小能力集处理。
      return null;
    }
  }

  /// 任一 `<oc:checksum>` / `<nc:checksum>` 带非空值即视为支持服务端哈希。
  static bool _hasChecksums(XmlDocument document) {
    for (final element in document.descendants.whereType<XmlElement>()) {
      if (element.name.local != 'checksum') continue;
      if (element.innerText.trim().isNotEmpty) return true;
    }
    return false;
  }

  /// Nextcloud 用 `-3` 表示「未知/不限」，这类值一律按 null 处理。
  static int? _quota(XmlDocument document, String localName) {
    for (final element in document.descendants.whereType<XmlElement>()) {
      if (element.name.local != localName) continue;
      final value = int.tryParse(element.innerText.trim());
      if (value == null) continue;
      return value < 0 ? null : value;
    }
    return null;
  }
}
