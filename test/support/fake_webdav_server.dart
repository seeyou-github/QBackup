import 'dart:convert';
import 'dart:io';

class FakeDavNode {
  FakeDavNode.directory({required this.modified, this.etag = 'dir'})
    : isDirectory = true,
      data = null,
      checksum = null;

  FakeDavNode.file(
    List<int> content, {
    required this.modified,
    this.etag,
    this.checksum,
  }) : isDirectory = false,
       data = content;

  final bool isDirectory;
  final List<int>? data;
  final DateTime modified;
  final String? etag;
  final String? checksum;
}

class FakeWebDavServer {
  FakeWebDavServer._(
    this._server, {
    required this.username,
    required this.password,
  });

  final HttpServer _server;
  final String username;
  final String password;
  final Map<String, FakeDavNode> nodes = {
    '': FakeDavNode.directory(modified: DateTime.utc(2026, 1, 1)),
  };
  int? forcedStatus;
  int _etagCounter = 0;
  String serverHeader = 'FakeWebDav/1.0';
  String davHeader = '1, 2';

  /// 根目录配额属性；为 null 时不下发（模拟不提供配额的服务器）。
  int? quotaAvailableBytes;
  int? quotaUsedBytes;

  /// 每次 PUT 的目标路径，用于断言走的是分块还是整文件。
  final List<String> putPaths = [];

  /// 收到的 Range 头，用于断言续传偏移。
  final List<String?> rangeHeaders = [];

  /// 模拟不支持 Range 的服务器：忽略 Range 头，始终返回 200 全量。
  bool ignoreRange = false;

  /// 模拟 TeraCloud 等服务器：目录路径不带尾斜杠时先回 301 要求加斜杠。
  /// Dart 的 HttpClient 只对 GET/HEAD 自动跟随重定向，PROPFIND 会原样拿到 3xx，
  /// 客户端必须自己跟。
  bool redirectDirectoryWithoutSlash = false;

  /// 重定向表：请求路径（含 `/dav` 前缀）→ Location；命中即 301。
  final Map<String, String> redirects = {};

  /// OPTIONS 的状态码；有些服务器（TeraCloud）会对它回 405。
  int optionsStatus = HttpStatus.ok;

  /// 是否重复下发 `DAV` 头。TeraCloud 会发两次，而 Dart 的
  /// `HttpHeaders.value()` 遇到多值会抛 `HttpException`。
  bool duplicateDavHeader = false;
  Set<String> allowMethods = {
    'OPTIONS',
    'GET',
    'PUT',
    'DELETE',
    'PROPFIND',
    'MKCOL',
    'MOVE',
    'COPY',
  };

  static Future<FakeWebDavServer> start({
    String username = 'user',
    String password = 'pass',
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeWebDavServer._(
      server,
      username: username,
      password: password,
    );
    server.listen(fake._handle);
    return fake;
  }

  String get baseUrl => 'http://127.0.0.1:${_server.port}/dav/';

  Future<void> close() => _server.close(force: true);

  void putDirectory(String path) {
    nodes[_normalize(path)] = FakeDavNode.directory(
      modified: DateTime.utc(2026, 1, 1),
    );
  }

  void putFile(
    String path,
    List<int> content, {
    DateTime? modified,
    String? checksum,
  }) {
    final normalized = _normalize(path);
    _ensureParent(normalized);
    nodes[normalized] = FakeDavNode.file(
      content,
      modified: modified ?? DateTime.utc(2026, 1, 1),
      etag: 'etag-${_etagCounter++}',
      checksum: checksum,
    );
  }

  bool exists(String path) => nodes.containsKey(_normalize(path));

  bool isDirectory(String path) =>
      nodes[_normalize(path)]?.isDirectory ?? false;

  List<int>? fileAt(String path) => nodes[_normalize(path)]?.data;

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      if (!_authorized(request)) {
        response.statusCode = HttpStatus.unauthorized;
        response.headers.set(
          HttpHeaders.wwwAuthenticateHeader,
          'Basic realm="fake"',
        );
        return;
      }

      final body = await request.fold<List<int>>(
        <int>[],
        (buffer, chunk) => buffer..addAll(chunk),
      );
      final status = forcedStatus;
      if (status != null) {
        response.statusCode = status;
        response.write('forced failure');
        return;
      }

      final redirect = redirects[request.uri.path];
      if (redirect != null) {
        response.statusCode = HttpStatus.movedPermanently;
        response.headers.set(HttpHeaders.locationHeader, redirect);
        return;
      }
      if (redirectDirectoryWithoutSlash && !request.uri.path.endsWith('/')) {
        final node = nodes[_relativePath(request)];
        if (node != null && node.isDirectory) {
          response.statusCode = HttpStatus.movedPermanently;
          response.headers.set(
            HttpHeaders.locationHeader,
            '${request.uri.path}/',
          );
          return;
        }
      }

      switch (request.method) {
        case 'OPTIONS':
          response.statusCode = optionsStatus;
          response.headers.set('Allow', allowMethods.join(', '));
          response.headers.set('DAV', davHeader);
          if (duplicateDavHeader) response.headers.add('DAV', '3');
          response.headers.set(HttpHeaders.serverHeader, serverHeader);
          break;
        case 'PROPFIND':
          _propfind(request, response);
          break;
        case 'MKCOL':
          _mkcol(request, response);
          break;
        case 'PUT':
          _put(request, response, body);
          break;
        case 'GET':
          _get(request, response);
          break;
        case 'MOVE':
          _move(request, response);
          break;
        case 'COPY':
          _copy(request, response);
          break;
        case 'DELETE':
          _delete(request, response);
          break;
        default:
          response.statusCode = HttpStatus.methodNotAllowed;
      }
    } catch (error) {
      response.statusCode = HttpStatus.internalServerError;
      response.write('fake server error: $error');
    } finally {
      await response.close();
    }
  }

  bool _authorized(HttpRequest request) {
    final expected = base64Encode(utf8.encode('$username:$password'));
    final header = request.headers.value(HttpHeaders.authorizationHeader);
    return header == 'Basic $expected';
  }

  void _propfind(HttpRequest request, HttpResponse response) {
    final path = _relativePath(request);
    final node = nodes[path];
    if (node == null) {
      response.statusCode = HttpStatus.notFound;
      response.write('not found');
      return;
    }

    final depth = request.headers.value('Depth') ?? '1';
    final targets = <MapEntry<String, FakeDavNode>>[MapEntry(path, node)];
    if (depth != '0' && node.isDirectory) {
      targets.addAll(_children(path));
    }

    final buffer = StringBuffer(
      '<?xml version="1.0" encoding="utf-8"?>'
      '<d:multistatus xmlns:d="DAV:" '
      'xmlns:oc="http://owncloud.org/ns" '
      'xmlns:nc="http://nextcloud.org/ns">',
    );
    for (final entry in targets) {
      buffer.write(_entryXml(entry.key, entry.value));
    }
    buffer.write('</d:multistatus>');

    response.statusCode = 207;
    response.headers.contentType = ContentType(
      'application',
      'xml',
      charset: 'utf-8',
    );
    response.write(buffer.toString());
  }

  void _mkcol(HttpRequest request, HttpResponse response) {
    final path = _relativePath(request);
    if (path.isEmpty || nodes.containsKey(path)) {
      response.statusCode = HttpStatus.methodNotAllowed;
      return;
    }
    if (!_parentExists(path)) {
      response.statusCode = HttpStatus.conflict;
      return;
    }
    nodes[path] = FakeDavNode.directory(modified: DateTime.utc(2026, 1, 1));
    response.statusCode = HttpStatus.created;
  }

  void _put(HttpRequest request, HttpResponse response, List<int> body) {
    final path = _relativePath(request);
    putPaths.add(path);
    if (path.isEmpty) {
      response.statusCode = HttpStatus.conflict;
      return;
    }
    if (!_parentExists(path)) {
      response.statusCode = HttpStatus.conflict;
      return;
    }
    final existed = nodes.containsKey(path);
    nodes[path] = FakeDavNode.file(
      body,
      modified: DateTime.now().toUtc(),
      etag: 'etag-${_etagCounter++}',
    );
    response.statusCode = existed ? HttpStatus.noContent : HttpStatus.created;
  }

  void _get(HttpRequest request, HttpResponse response) {
    final node = nodes[_relativePath(request)];
    final data = node?.data;
    if (node == null || data == null) {
      response.statusCode = HttpStatus.notFound;
      return;
    }

    final range = request.headers.value(HttpHeaders.rangeHeader);
    rangeHeaders.add(range);
    if (range != null && !ignoreRange) {
      // 两种写法都要认：`bytes=N-`（续传）和 `bytes=N-M`（分段下载）。
      final match = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
      final start = int.tryParse(match?.group(1) ?? '');
      final endText = match?.group(2) ?? '';
      final requestedEnd = endText.isEmpty ? null : int.tryParse(endText);
      if (start != null && start < data.length) {
        var end = requestedEnd ?? (data.length - 1);
        if (end >= data.length) end = data.length - 1;
        if (end < start) end = start;
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/${data.length}',
        );
        response.headers.contentLength = end - start + 1;
        response.add(data.sublist(start, end + 1));
        return;
      }
    }

    response.statusCode = HttpStatus.ok;
    response.headers.contentLength = data.length;
    response.add(data);
  }

  void _move(HttpRequest request, HttpResponse response) {
    final from = _relativePath(request);
    final destination = request.headers.value('Destination');
    if (destination == null) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    final to = _relativeSegments(Uri.parse(destination).pathSegments);
    if (to.isEmpty || !_parentExists(to)) {
      response.statusCode = HttpStatus.conflict;
      return;
    }

    // Nextcloud 分块组装：MOVE <chunkDir>/.file → 目标，按块名顺序拼接。
    if (from == '.file' || from.endsWith('/.file')) {
      _assembleChunks(request, response, from, to);
      return;
    }

    if (!nodes.containsKey(from)) {
      response.statusCode = HttpStatus.notFound;
      return;
    }

    final moving = Map.of(nodes);
    for (final entry in moving.entries) {
      if (entry.key == from || entry.key.startsWith('$from/')) {
        final suffix = entry.key.substring(from.length);
        nodes.remove(entry.key);
        nodes['$to$suffix'] = entry.value;
      }
    }
    response.statusCode = HttpStatus.created;
  }

  /// 服务端复制：文件直接复制一份；集合按 `Depth` 决定是否带子项。
  void _copy(HttpRequest request, HttpResponse response) {
    final from = _relativePath(request);
    final destination = request.headers.value('Destination');
    if (destination == null) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    final to = _relativeSegments(Uri.parse(destination).pathSegments);
    if (from.isEmpty || to.isEmpty || !_parentExists(to)) {
      response.statusCode = HttpStatus.conflict;
      return;
    }
    final source = nodes[from];
    if (source == null) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    final depth = request.headers.value('Depth') ?? 'infinity';
    final existed = nodes.containsKey(to);
    final copied = <String, FakeDavNode>{to: source};
    if (source.isDirectory && depth != '0') {
      final prefix = '$from/';
      for (final entry in nodes.entries) {
        if (!entry.key.startsWith(prefix)) continue;
        copied['$to${entry.key.substring(from.length)}'] = entry.value;
      }
    }
    nodes.addAll(copied);
    response.statusCode = existed ? HttpStatus.noContent : HttpStatus.created;
  }

  void _assembleChunks(
    HttpRequest request,
    HttpResponse response,
    String from,
    String to,
  ) {
    final dir = from.endsWith('/.file')
        ? from.substring(0, from.length - '.file'.length - 1)
        : '';
    final prefix = dir.isEmpty ? '' : '$dir/';
    final chunks =
        nodes.entries
            .where(
              (entry) =>
                  entry.key.startsWith(prefix) &&
                  !entry.value.isDirectory &&
                  int.tryParse(_basename(entry.key)) != null,
            )
            .toList()
          ..sort((a, b) => _basename(a.key).compareTo(_basename(b.key)));
    if (chunks.isEmpty) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    final bytes = <int>[];
    for (final chunk in chunks) {
      bytes.addAll(chunk.value.data ?? const <int>[]);
    }
    nodes[to] = FakeDavNode.file(
      bytes,
      modified: DateTime.now().toUtc(),
      etag: 'etag-${_etagCounter++}',
    );
    nodes.removeWhere(
      (key, _) => key == dir || (prefix.isNotEmpty && key.startsWith(prefix)),
    );
    response.statusCode = HttpStatus.created;
  }

  void _delete(HttpRequest request, HttpResponse response) {
    final path = _relativePath(request);
    final node = nodes[path];
    if (node == null) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    if (node.isDirectory) {
      nodes.removeWhere((key, _) => key == path || key.startsWith('$path/'));
    } else {
      nodes.remove(path);
    }
    response.statusCode = HttpStatus.noContent;
  }

  String _entryXml(String path, FakeDavNode node) {
    final buffer = StringBuffer()
      ..write('<d:response><d:href>')
      ..write(_escape(_href(path, node.isDirectory)))
      ..write('</d:href><d:propstat><d:prop><d:resourcetype>');
    if (node.isDirectory) {
      buffer.write('<d:collection/>');
    }
    buffer.write('</d:resourcetype>');
    if (!node.isDirectory) {
      buffer.write(
        '<d:getcontentlength>${node.data!.length}</d:getcontentlength>',
      );
    }
    buffer
      ..write('<d:getlastmodified>')
      ..write(HttpDate.format(node.modified))
      ..write('</d:getlastmodified>');
    final etag = node.etag;
    if (etag != null) {
      buffer
        ..write('<d:getetag>"')
        ..write(etag)
        ..write('"</d:getetag>');
    }
    buffer
      ..write('<d:displayname>')
      ..write(_escape(_basename(path)))
      ..write('</d:displayname>');
    if (path.isEmpty) {
      final available = quotaAvailableBytes;
      final used = quotaUsedBytes;
      if (available != null) {
        buffer.write(
          '<nc:quota-available-bytes>$available</nc:quota-available-bytes>',
        );
      }
      if (used != null) {
        buffer.write('<nc:quota-used-bytes>$used</nc:quota-used-bytes>');
      }
    }
    final checksum = node.checksum;
    if (checksum != null) {
      buffer
        ..write('<oc:checksum>')
        ..write(_escape(checksum))
        ..write('</oc:checksum>');
    }
    buffer.write(
      '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
    );
    return buffer.toString();
  }

  Iterable<MapEntry<String, FakeDavNode>> _children(String directory) {
    final prefix = directory.isEmpty ? '' : '$directory/';
    return nodes.entries.where((entry) {
      if (entry.key.isEmpty || entry.key == directory) return false;
      if (!entry.key.startsWith(prefix)) return false;
      return !entry.key.substring(prefix.length).contains('/');
    });
  }

  String _relativePath(HttpRequest request) =>
      _relativeSegments(request.uri.pathSegments);

  String _relativeSegments(Iterable<String> segments) {
    final parts = segments.where((segment) => segment.isNotEmpty).toList();
    if (parts.isNotEmpty && parts.first == 'dav') parts.removeAt(0);
    return parts.join('/');
  }

  String _href(String path, bool isDirectory) {
    final encoded = path
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .map(Uri.encodeComponent)
        .join('/');
    if (encoded.isEmpty) return '/dav/';
    return isDirectory ? '/dav/$encoded/' : '/dav/$encoded';
  }

  bool _parentExists(String path) {
    final index = path.lastIndexOf('/');
    final parent = index < 0 ? '' : path.substring(0, index);
    return nodes[parent]?.isDirectory ?? false;
  }

  void _ensureParent(String path) {
    final index = path.lastIndexOf('/');
    if (index < 0) return;
    final parent = path.substring(0, index);
    _ensureDirectory(parent);
  }

  void _ensureDirectory(String path) {
    if (path.isEmpty) return;
    putDirectory(path);
    _ensureParent(path);
  }

  String _basename(String path) {
    final index = path.lastIndexOf('/');
    return index < 0 ? path : path.substring(index + 1);
  }

  static String _normalize(String path) =>
      path.split('/').where((segment) => segment.isNotEmpty).join('/');

  static String _escape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}
