import 'dart:io';

import 'package:xml/xml.dart';

import '../../domain/models/remote_entry.dart';
import 'webdav_path.dart';

class PropfindParser {
  const PropfindParser._();

  static const requestBody =
      '<?xml version="1.0" encoding="utf-8"?>'
      '<d:propfind xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">'
      '<d:prop>'
      '<d:resourcetype/>'
      '<d:getcontentlength/>'
      '<d:getlastmodified/>'
      '<d:creationdate/>'
      '<d:quota-available-bytes/>'
      '<d:quota-used-bytes/>'
      '<d:getetag/>'
      '<d:displayname/>'
      '<oc:checksum/>'
      '</d:prop>'
      '</d:propfind>';

  static List<RemoteEntry> parse(
    String xmlText, {
    required String basePath,
    required String requestPath,
    bool skipSelf = true,
  }) {
    final document = XmlDocument.parse(xmlText);
    final entries = <RemoteEntry>[];
    final selfPath = WebDavPath.normalize(requestPath);

    for (final response in _elements(document, 'response')) {
      final hrefElement = _first(response, 'href');
      if (hrefElement == null) continue;
      final href = hrefElement.innerText.trim();
      if (href.isEmpty) continue;

      final hrefUri = Uri.tryParse(href);
      final hrefPath = hrefUri == null
          ? href
          : _decodedPath(hrefUri, href.endsWith('/'));
      final relative = WebDavPath.stripBasePath(hrefPath, basePath);
      if (skipSelf && relative == selfPath) continue;

      final prop = _propElement(response);
      if (prop == null) continue;

      final isDirectory = _hasCollection(prop) || href.endsWith('/');

      final sizeText = _first(prop, 'getcontentlength')?.innerText.trim();
      final modifiedText = _first(prop, 'getlastmodified')?.innerText.trim();
      final createdText = _first(prop, 'creationdate')?.innerText.trim();
      final checksums = <String, String>{};
      for (final element in _elements(prop, 'checksum')) {
        final value = element.innerText.trim();
        final separator = value.indexOf(':');
        if (separator > 0) {
          checksums[value.substring(0, separator).toLowerCase()] = value
              .substring(separator + 1)
              .trim();
        }
      }

      entries.add(
        RemoteEntry(
          path: relative,
          isDirectory: isDirectory,
          size: int.tryParse(sizeText ?? '') ?? 0,
          modified: _parseDate(modifiedText),
          created: _parseDate(createdText),
          etag: _first(prop, 'getetag')?.innerText.trim().replaceAll('"', ''),
          serverChecksums: checksums,
        ),
      );
    }

    return entries;
  }

  static String _decodedPath(Uri uri, bool trailingSlash) {
    final segments = uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .join('/');
    final leading = uri.path.startsWith('/') ? '/' : '';
    final trailing = trailingSlash && segments.isNotEmpty ? '/' : '';
    return '$leading$segments$trailing';
  }

  static Iterable<XmlElement> _elements(XmlNode node, String localName) => node
      .descendants
      .whereType<XmlElement>()
      .where((element) => element.name.local == localName);

  static XmlElement? _first(XmlElement node, String localName) {
    for (final element in _elements(node, localName)) {
      return element;
    }
    return null;
  }

  static XmlElement? _propElement(XmlElement response) {
    XmlElement? fallback;
    for (final propstat in _elements(response, 'propstat')) {
      final prop = _first(propstat, 'prop');
      if (prop == null) continue;
      fallback ??= prop;
      final status = _first(propstat, 'status')?.innerText ?? '';
      if (status.contains('200')) return prop;
    }
    return fallback;
  }

  static bool _hasCollection(XmlElement prop) {
    final resourceType = _first(prop, 'resourcetype');
    if (resourceType == null) return false;
    return _elements(resourceType, 'collection').isNotEmpty;
  }

  static DateTime? _parseDate(String? value) {
    if (value == null || value.isEmpty) return null;
    // creationdate 是 ISO8601，getlastmodified 是 HTTP 日期；两种都可能出现。
    final iso = DateTime.tryParse(value);
    if (iso != null) return iso;
    try {
      return HttpDate.parse(value);
    } on HttpException {
      // 服务端给了无法识别的日期：当作没提供，别让整次列表解析失败。
      return null;
    } on FormatException {
      return null;
    }
  }
}
