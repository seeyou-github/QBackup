import 'package:xml/xml.dart';

import '../../domain/models/remote_capabilities.dart';

/// WebDAV 能力探测（设计文档 §6.4）。
///
/// 只做解析：输入是 `OPTIONS` 的 `Allow`/`DAV`/`Server` 头与根目录
/// `PROPFIND` 的原始 XML，输出 [RemoteCapabilities]。不发请求，便于用
/// fixtures 覆盖各家的服务器差异。
///
/// 判断只依赖服务端声明的 DAV 扩展，不识别品牌/版本号：靠 `Server` 头里的
/// 产品名分支，换个发行版或中间加了反向代理就会失效。
class CapabilityProbe {
  const CapabilityProbe._();

  static RemoteCapabilities parse({
    String allow = '',
    String dav = '',
    String server = '',
    String rootXml = '',
  }) {
    final methods = _splitHeader(allow).map((m) => m.toUpperCase()).toSet();
    final davClasses = _splitHeader(dav);

    final chunkUpload = davClasses.any(
      (davClass) => davClass.toLowerCase() == 'extended-mkcol',
    );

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
      chunkUpload: chunkUpload,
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
      quotaAvailableBytes: quotaAvailable,
      quotaUsedBytes: quotaUsed,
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

  /// 部分服务端用负数表示「未知/不限」，这类值一律按 null 处理。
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
