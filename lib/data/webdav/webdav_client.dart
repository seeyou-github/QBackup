import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/errors/app_error.dart';
import '../../domain/models/remote_capabilities.dart';
import '../../domain/models/remote_entry.dart';
import 'capability.dart';
import 'chunk_uploader.dart';
import 'propfind.dart';
import 'range_download.dart';
import 'webdav_path.dart';

class WebDavConfig {
  WebDavConfig({
    required String baseUrl,
    required this.username,
    required this.password,
    this.allowInsecureHttp = false,
    this.connectTimeout = const Duration(seconds: 15),
    this.idleTimeout = const Duration(minutes: 5),
    this.userAgent = 'QBackup/0.1.0',
  }) : baseUrl = _parseBase(baseUrl) {
    if (this.baseUrl.scheme != 'https' && !allowInsecureHttp) {
      throw const AppError(
        AppErrorCategory.config,
        code: 'webdav.insecure',
        message: 'HTTPS is required unless explicitly allowed',
      );
    }
  }

  final Uri baseUrl;
  final String username;
  final String password;
  final bool allowInsecureHttp;
  final Duration connectTimeout;
  final Duration idleTimeout;
  final String userAgent;

  static Uri _parseBase(String value) {
    final uri = Uri.parse(value.trim());
    if (!uri.hasScheme || uri.host.isEmpty) {
      throw const AppError(
        AppErrorCategory.config,
        code: 'webdav.invalidUrl',
        message: 'Invalid WebDAV URL',
      );
    }
    final path = uri.path.endsWith('/') ? uri.path : '${uri.path}/';
    return uri.replace(path: path);
  }
}

class WebDavClient implements ChunkSink, RangeSource {
  WebDavClient(this.config, {HttpClient? httpClient})
    : _http = httpClient ?? HttpClient() {
    _http.connectionTimeout = config.connectTimeout;
    _http.idleTimeout = config.idleTimeout;
  }

  final WebDavConfig config;
  final HttpClient _http;
  final Set<String> _ensuredDirectories = {};
  RemoteCapabilities? _capabilities;

  String get _basePath {
    final segments = config.baseUrl.pathSegments.where(
      (segment) => segment.isNotEmpty,
    );
    return segments.isEmpty ? '/' : '/${segments.join('/')}/';
  }

  Uri _uri(String path, {bool trailingSlash = false}) {
    final segments = <String>[
      ...config.baseUrl.pathSegments.where((segment) => segment.isNotEmpty),
      ...WebDavPath.split(path),
    ];
    if (trailingSlash) segments.add('');
    return config.baseUrl.replace(pathSegments: segments);
  }

  Future<HttpClientRequest> _open(String method, Uri uri) async {
    final request = await _http
        .openUrl(method, uri)
        .timeout(config.connectTimeout);
    final credentials = base64Encode(
      utf8.encode('${config.username}:${config.password}'),
    );
    request.headers.set(HttpHeaders.authorizationHeader, 'Basic $credentials');
    request.headers.set(HttpHeaders.userAgentHeader, config.userAgent);
    return request;
  }

  @override
  Future<List<RemoteEntry>> list(String path) async {
    final xmlText = await propfind(path, depth: '1');
    return PropfindParser.parse(
      xmlText,
      basePath: _basePath,
      requestPath: path,
    );
  }

  /// 原始 PROPFIND：能力探测需要未解析的 XML（配额、属性都在里面）。
  Future<String> propfind(String path, {String depth = '1'}) async {
    return _guard(() async {
      final request = await _open(
        'PROPFIND',
        _uri(path, trailingSlash: path.isEmpty),
      );
      request.headers.set('Depth', depth);
      request.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/xml; charset=utf-8',
      );
      final body = utf8.encode(PropfindParser.requestBody);
      request.contentLength = body.length;
      request.add(body);

      final response = await request.close();
      if (response.statusCode != HttpStatus.multiStatus) {
        await _throwFor(response, path);
      }
      return utf8.decoder.bind(response).join();
    });
  }

  Future<RemoteEntry?> stat(String path) async {
    final uri = _uri(path, trailingSlash: path.isEmpty);
    return _guard(() async {
      final request = await _open('PROPFIND', uri);
      request.headers.set('Depth', '0');
      request.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/xml; charset=utf-8',
      );
      final body = utf8.encode(PropfindParser.requestBody);
      request.contentLength = body.length;
      request.add(body);

      final response = await request.close();
      if (response.statusCode == HttpStatus.notFound) {
        await response.drain<void>();
        return null;
      }
      if (response.statusCode != HttpStatus.multiStatus) {
        await _throwFor(response, path);
      }
      final xmlText = await utf8.decoder.bind(response).join();
      final entries = PropfindParser.parse(
        xmlText,
        basePath: _basePath,
        requestPath: path,
        skipSelf: false,
      );
      return entries.isEmpty ? null : entries.first;
    });
  }

  Future<RemoteCapabilities> probeCapabilities({bool refresh = false}) async {
    final cached = _capabilities;
    if (cached != null && !refresh) return cached;

    return _guard(() async {
      final request = await _open('OPTIONS', _uri(''));
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.noContent) {
        await _throwFor(response, '');
      }
      final allow = response.headers.value('allow') ?? '';
      final dav = response.headers.value('dav') ?? '';
      final server = response.headers.value(HttpHeaders.serverHeader) ?? '';
      await response.drain<void>();

      var rootXml = '';
      try {
        // 根目录 Depth:1 一次拿全：自身属性给配额，子项属性给 OC-Checksum。
        rootXml = await propfind('');
      } on AppError catch (error) {
        // 认证失败要暴露；其余（目录为空、服务器不支持该 Depth）按最小能力集。
        if (error.category == AppErrorCategory.auth) rethrow;
      }

      final capabilities = CapabilityProbe.parse(
        allow: allow,
        dav: dav,
        server: server,
        rootXml: rootXml,
      );
      _capabilities = capabilities;
      return capabilities;
    });
  }

  @override
  Future<void> mkdir(String path) async {
    return _guard(() async {
      final request = await _open('MKCOL', _uri(path, trailingSlash: true));
      final response = await request.close();
      if (response.statusCode == HttpStatus.methodNotAllowed) {
        await response.drain<void>();
        return;
      }
      await _ensure(response, path, {200, 201, 204});
    });
  }

  Future<void> ensureDirectory(String path) async {
    var current = '';
    for (final segment in WebDavPath.split(path)) {
      current = current.isEmpty ? segment : '$current/$segment';
      if (_ensuredDirectories.contains(current)) continue;
      await mkdir(current);
      _ensuredDirectories.add(current);
    }
  }

  Future<void> upload(
    String path,
    Stream<List<int>> data, {
    int? length,
  }) async {
    return _guard(() async {
      await ensureDirectory(WebDavPath.dirname(path));
      final request = await _open('PUT', _uri(path));
      request.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/octet-stream',
      );
      if (length != null) request.contentLength = length;
      await request.addStream(data);
      final response = await request.close();
      await _ensure(response, path, {200, 201, 204});
    });
  }

  Future<void> download(String path, StreamSink<List<int>> sink) async {
    return _guard(() async {
      final request = await _open('GET', _uri(path));
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.partialContent) {
        await _throwFor(response, path);
      }
      await sink.addStream(response);
    });
  }

  Future<List<int>> readFile(String path) async {
    return _guard(() async {
      final request = await _open('GET', _uri(path));
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.partialContent) {
        await _throwFor(response, path);
      }
      return response.fold<List<int>>(
        <int>[],
        (buffer, chunk) => buffer..addAll(chunk),
      );
    });
  }

  /// 抽样回读（设计文档 §6.6 L4）：GET + Range；服务器忽略 Range 时取前
  /// [length] 字节。
  Future<List<int>> readRange(String path, int offset, int length) async {
    return _guard(() async {
      final request = await _open('GET', _uri(path));
      request.headers.set(
        HttpHeaders.rangeHeader,
        'bytes=$offset-${offset + length - 1}',
      );
      final response = await request.close();
      final partial = response.statusCode == HttpStatus.partialContent;
      if (!partial && response.statusCode != HttpStatus.ok) {
        await _throwFor(response, path);
      }
      if (partial) {
        return response.fold<List<int>>(
          <int>[],
          (buffer, chunk) => buffer..addAll(chunk),
        );
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response) {
        final remaining = length - builder.length;
        if (chunk.length >= remaining) {
          builder.add(chunk.sublist(0, remaining));
          break;
        }
        builder.add(chunk);
      }
      return builder.takeBytes();
    });
  }

  @override
  @override
  Future<int?> sizeOf(String path) async => (await stat(path))?.size;

  /// Range GET：从 [offset] 起读；服务端忽略 Range 时 [RangeStream.resumed] 为 false。
  @override
  Future<RangeStream> read(String path, {required int offset}) async {
    return _guard(() async {
      final request = await _open('GET', _uri(path));
      if (offset > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
      }
      final response = await request.close();

      if (response.statusCode == HttpStatus.partialContent) {
        final contentRange = response.headers.value(
          HttpHeaders.contentRangeHeader,
        );
        return RangeStream(
          resumed: true,
          stream: response,
          totalBytes: _totalFromContentRange(contentRange),
        );
      }
      if (response.statusCode != HttpStatus.ok) {
        await _throwFor(response, path);
      }
      final length = response.contentLength;
      return RangeStream(
        resumed: false,
        stream: response,
        totalBytes: length >= 0 ? length : null,
      );
    });
  }

  /// `bytes 4-9/10` → 10；无法解析时返回 null。
  static int? _totalFromContentRange(String? value) {
    if (value == null) return null;
    final slash = value.lastIndexOf('/');
    if (slash < 0 || slash == value.length - 1) return null;
    return int.tryParse(value.substring(slash + 1).trim());
  }

  @override
  Future<void> move(
    String from,
    String to, {
    Map<String, String>? headers,
  }) async {
    return _guard(() async {
      final request = await _open('MOVE', _uri(from));
      request.headers.set('Destination', _uri(to).toString());
      request.headers.set('Overwrite', 'T');
      headers?.forEach(request.headers.set);
      final response = await request.close();
      await _ensure(response, from, {200, 201, 204});
    });
  }

  /// 分块 PUT：块名即偏移，服务端按字典序组装。
  @override
  Future<void> putChunk(
    String path,
    Stream<List<int>> data, {
    required int length,
    Map<String, String>? headers,
  }) async {
    return _guard(() async {
      final request = await _open('PUT', _uri(path));
      request.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/octet-stream',
      );
      headers?.forEach(request.headers.set);
      request.contentLength = length;
      await request.addStream(data);
      final response = await request.close();
      await _ensure(response, path, {200, 201, 204});
    });
  }

  @override
  Future<void> delete(String path) async {
    return _guard(() async {
      final request = await _open('DELETE', _uri(path));
      final response = await request.close();
      if (response.statusCode == HttpStatus.notFound) {
        await response.drain<void>();
        return;
      }
      await _ensure(response, path, {200, 201, 204});
    });
  }

  void close() {
    _capabilities = null;
    _http.close(force: true);
  }

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on AppError {
      rethrow;
    } on HandshakeException catch (error) {
      throw AppError(
        AppErrorCategory.tls,
        code: 'webdav.tls',
        message: error.message,
      );
    } on CertificateException catch (error) {
      throw AppError(
        AppErrorCategory.tls,
        code: 'webdav.certificate',
        message: error.toString(),
      );
    } on SocketException catch (error) {
      throw AppError(
        AppErrorCategory.network,
        code: 'webdav.network',
        message: error.message,
      );
    } on TimeoutException catch (error) {
      throw AppError(
        AppErrorCategory.network,
        code: 'webdav.timeout',
        message: error.message,
      );
    } on HttpException catch (error) {
      throw AppError(
        AppErrorCategory.network,
        code: 'webdav.http',
        message: error.message,
      );
    } on IOException catch (error) {
      throw AppError(
        AppErrorCategory.network,
        code: 'webdav.io',
        message: error.toString(),
      );
    }
  }

  Future<void> _ensure(
    HttpClientResponse response,
    String path,
    Set<int> expected,
  ) async {
    if (expected.contains(response.statusCode)) {
      await response.drain<void>();
      return;
    }
    await _throwFor(response, path);
  }

  Future<Never> _throwFor(HttpClientResponse response, String path) async {
    final builder = BytesBuilder(copy: false);
    var remaining = 512;
    await for (final chunk in response) {
      if (chunk.length >= remaining) {
        builder.add(chunk.sublist(0, remaining));
        break;
      }
      builder.add(chunk);
      remaining -= chunk.length;
    }
    final snippet = utf8
        .decode(builder.takeBytes(), allowMalformed: true)
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    throw _mapStatus(
      response.statusCode,
      path,
      snippet,
      retryAfter: _parseRetryAfter(response.headers.value('retry-after')),
    );
  }

  Duration? _parseRetryAfter(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final seconds = int.tryParse(value.trim());
    if (seconds != null) return Duration(seconds: seconds);
    try {
      final date = HttpDate.parse(value.trim());
      final delta = date.difference(DateTime.now());
      return delta.isNegative ? Duration.zero : delta;
    } on FormatException {
      return null;
    }
  }

  AppError _mapStatus(
    int status,
    String path,
    String snippet, {
    Duration? retryAfter,
  }) {
    final message =
        'HTTP $status for $path${snippet.isEmpty ? '' : ': $snippet'}';
    if (status == 401 || status == 403) {
      return AppError(
        AppErrorCategory.auth,
        code: 'webdav.$status',
        message: message,
      );
    }
    if (status == 404) {
      return AppError(
        AppErrorCategory.config,
        code: 'webdav.notFound',
        message: message,
      );
    }
    if (status == 409 || status == 412 || status == 423) {
      return AppError(
        AppErrorCategory.conflict,
        code: 'webdav.$status',
        message: message,
      );
    }
    if (status == 429) {
      return AppError(
        AppErrorCategory.server,
        code: 'webdav.rateLimited',
        message: message,
        retryAfter: retryAfter,
      );
    }
    if (status == 507) {
      return AppError(
        AppErrorCategory.disk,
        code: 'webdav.insufficientStorage',
        message: message,
      );
    }
    return AppError(
      AppErrorCategory.server,
      code: 'webdav.$status',
      message: message,
      retryAfter: retryAfter,
    );
  }
}
