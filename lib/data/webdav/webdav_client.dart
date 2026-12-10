import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/models/remote_capabilities.dart';
import '../../domain/models/remote_entry.dart';
import '../../platform/system_proxy.dart';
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
    // 空闲连接在池里留多久。必须小于服务端的 keep-alive 超时（Apache 默认
    // 5 秒）：TeraCloud 这类服务端几秒就主动关掉空闲连接，客户端却当它还活着，
    // 下一次大文件 PUT 一写就吃 RST（webdav.network / webdav.http）。
    this.idleTimeout = const Duration(seconds: 3),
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
    // 默认跟系统代理走：Windows 上开着代理软件的用户，直连多半是连不上的。
    : _http = httpClient ?? createHttpClient() {
    _base = config.baseUrl;
    _http.connectionTimeout = config.connectTimeout;
    _http.idleTimeout = config.idleTimeout;
  }

  final WebDavConfig config;
  final HttpClient _http;
  final Set<String> _ensuredDirectories = {};
  RemoteCapabilities? _capabilities;

  /// 实际使用的基地址。根目录被 301/302 到区域节点（TeraCloud 的
  /// `ogi.teracloud.jp` → `svXXXX.teracloud.jp`）后换掉，后续请求不再多一跳。
  late Uri _base;

  /// 是否已经有过一次成功请求；没有的话流式 PUT 之前先探一次根，
  /// 避免把 GB 级数据发到会被重定向的地址上（流没法重放）。
  bool _baseResolved = false;

  /// 是否已被关闭；暂停/取消会强断在途连接，之后不能再拿同一个 HttpClient
  /// 重开请求（会抛裸 `StateError: Client is closed`）。
  bool _closed = false;

  /// 这次关闭是否由暂停/取消主动触发（与普通的配置重建区分开）。
  bool _aborted = false;

  static const _maxRedirects = 5;

  /// Dart 的 HttpClient 只对 GET/HEAD 自动跟随重定向，PROPFIND / MKCOL / PUT /
  /// MOVE / DELETE 拿到的是原始 3xx。rclone 用 PreserveMethodRedirectFn 保持方法
  /// 不变地跟随，这里做等价的事：同方法重发、最多 5 跳、禁止降到 http。
  static bool _isRedirect(int status) =>
      status == HttpStatus.movedPermanently ||
      status == HttpStatus.found ||
      status == HttpStatus.seeOther ||
      status == HttpStatus.temporaryRedirect ||
      status == HttpStatus.permanentRedirect;

  String get _basePath {
    final segments = _base.pathSegments.where((segment) => segment.isNotEmpty);
    return segments.isEmpty ? '/' : '/${segments.join('/')}/';
  }

  Uri _uri(String path, {bool trailingSlash = false}) {
    final segments = <String>[
      ..._base.pathSegments.where((segment) => segment.isNotEmpty),
      ...WebDavPath.split(path),
    ];
    // 根目录永远带尾斜杠：不带的话 Apache/TeraCloud 会先回 302 再加斜杠，
    // 平白多一跳，而 302 后的连接复用还容易撞上 HttpException。
    if (trailingSlash || path.isEmpty) segments.add('');
    return _base.replace(pathSegments: segments);
  }

  /// 多值安全的响应头读取。
  ///
  /// `HttpHeaders.value()` 在同一个头出现多次时会直接抛
  /// `HttpException: More than one value for header ...`，而 DAV 服务器
  /// （TeraCloud 就是）经常重复下发 `DAV:`——RFC 4918 明确允许。这里统一按
  /// 逗号拼成一个值，语义上与单值合并一致。
  static String _header(HttpClientResponse response, String name) =>
      (response.headers[name] ?? const <String>[]).join(', ');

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

  /// 发一个可重放的请求（无 body 或 body 是 `List<int>`）并跟随重定向。
  ///
  /// 流式 PUT 不能重放，走 [_open]；调用前用 [_resolveBase] 先把基地址探好。
  ///
  /// 命中 `HttpException` 会整段重发一次：连接池里的旧 keep-alive 连接可能已被
  /// 服务端关掉，而 Dart 只对 GET/HEAD 自动重试，其它方法直接抛
  /// `HttpException: Connection closed before full header was received`。
  /// 走这条路的请求（OPTIONS/PROPFIND/MKCOL/MOVE/DELETE/GET）都是幂等的。
  Future<HttpClientResponse> _send(
    String method,
    Uri uri, {
    Map<String, String>? headers,
    List<int>? body,
  }) async {
    try {
      return await _sendOnce(method, uri, headers: headers, body: body);
    } on HttpException {
      return _sendOnce(method, uri, headers: headers, body: body);
    }
  }

  Future<HttpClientResponse> _sendOnce(
    String method,
    Uri uri, {
    Map<String, String>? headers,
    List<int>? body,
  }) async {
    final watch = Stopwatch()..start();
    var current = uri;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      final HttpClientRequest request;
      final HttpClientResponse response;
      try {
        request = await _open(method, current);
        headers?.forEach(request.headers.set);
        if (body != null) {
          request.contentLength = body.length;
          request.add(body);
        }
        response = await request.close();
      } on Object catch (error, stack) {
        // 网络层失败要把方法/地址/耗时都记下来，否则只看异常根本不知道请求的是谁。
        AppLogger.instance.exception('webdav', 'request.failed', error, stack, {
          'method': method,
          'url': current.toString(),
          'ms': watch.elapsedMilliseconds,
          'bodyBytes': body?.length ?? 0,
        });
        rethrow;
      }
      if (!_isRedirect(response.statusCode)) {
        _baseResolved = true;
        AppLogger.instance.debug('webdav', 'request', {
          'method': method,
          'url': current.toString(),
          'status': response.statusCode,
          'ms': watch.elapsedMilliseconds,
          'reqBytes': body?.length ?? 0,
          if (request.headers.value(HttpHeaders.rangeHeader) != null)
            'range': request.headers.value(HttpHeaders.rangeHeader) ?? '',
        });
        return response;
      }
      AppLogger.instance.debug('webdav', 'request.redirect', {
        'method': method,
        'url': current.toString(),
        'status': response.statusCode,
        'hop': hop + 1,
        'ms': watch.elapsedMilliseconds,
      });
      final location = response.headers[HttpHeaders.locationHeader]?.first;
      await response.drain<void>();
      if (location == null || location.isEmpty) {
        throw AppError(
          AppErrorCategory.server,
          code: 'webdav.redirect',
          message: 'HTTP ${response.statusCode} without Location for $current',
        );
      }
      final next = current.resolve(location);
      if (next.scheme != 'https' && !config.allowInsecureHttp) {
        // 不接受降级到明文的重定向，否则口令会裸奔（除非用户显式允许 http）。
        throw const AppError(
          AppErrorCategory.config,
          code: 'webdav.insecureRedirect',
          message: 'Redirect downgraded to a non-https scheme',
        );
      }
      _adoptBase(current, next);
      current = next;
    }
    throw AppError(
      AppErrorCategory.server,
      code: 'webdav.redirectLoop',
      message: 'Too many redirects for $uri',
    );
  }

  /// 根目录本身被重定向时换掉基地址（`/dav/` → 区域节点的 `/dav/`）。
  void _adoptBase(Uri requestUri, Uri location) {
    final basePath = _base.path;
    final trimmed = basePath.endsWith('/')
        ? basePath.substring(0, basePath.length - 1)
        : basePath;
    if (requestUri.path != basePath && requestUri.path != trimmed) return;
    _base = location.replace(
      path: location.path.endsWith('/') ? location.path : '${location.path}/',
    );
  }

  /// 流式请求（PUT）之前确保基地址已解析：没有成功请求过就先探一次根。
  Future<void> _resolveBase() async {
    if (_baseResolved) return;
    try {
      await propfind('', depth: '0');
    } on AppError {
      // 探测失败不阻断：真正的错误留给后续请求上报。
    }
    _baseResolved = true;
  }

  @override
  Future<List<RemoteEntry>> list(String path) async {
    // 列目录必须带尾斜杠：不带的话 TeraCloud 等会先回 301 再加斜杠，
    // 虽然现在会跟随，但少一跳更稳（也避免服务器把 301 当错误返回）。
    final xmlText = await propfind(path, depth: '1', directory: true);
    return PropfindParser.parse(
      xmlText,
      basePath: _basePath,
      requestPath: path,
    );
  }

  /// 原始 PROPFIND：能力探测需要未解析的 XML（配额、属性都在里面）。
  Future<String> propfind(
    String path, {
    String depth = '1',
    bool directory = false,
  }) async {
    return _guard(() async {
      final response = await _send(
        'PROPFIND',
        _uri(path, trailingSlash: path.isEmpty || directory),
        headers: {
          'Depth': depth,
          HttpHeaders.contentTypeHeader: 'application/xml; charset=utf-8',
        },
        body: utf8.encode(PropfindParser.requestBody),
      );
      if (response.statusCode != HttpStatus.multiStatus) {
        await _throwFor(response, path);
      }
      return utf8.decoder.bind(response).join();
    });
  }

  Future<RemoteEntry?> stat(String path) async {
    final uri = _uri(path, trailingSlash: path.isEmpty);
    return _guard(() async {
      final response = await _send(
        'PROPFIND',
        uri,
        headers: {
          'Depth': '0',
          HttpHeaders.contentTypeHeader: 'application/xml; charset=utf-8',
        },
        body: utf8.encode(PropfindParser.requestBody),
      );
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
      // OPTIONS 只是「顺便」拿 Allow/DAV/Server 三个头，不能当作连通性判据：
      // TeraCloud 等服务器会对 OPTIONS 回 405/403，但 PROPFIND 完全正常。
      var allow = '';
      var dav = '';
      var server = '';
      try {
        final response = await _send('OPTIONS', _uri(''));
        final ok =
            response.statusCode >= HttpStatus.ok &&
            response.statusCode < HttpStatus.multipleChoices;
        if (ok) {
          allow = _header(response, 'allow');
          dav = _header(response, 'dav');
          server = _header(response, HttpHeaders.serverHeader);
        }
        await response.drain<void>();
      } on AppError {
        // 探测头拿不到就退化成最小能力集，真正的连通性由下面的 PROPFIND 判定。
      }

      // 根目录 Depth:1 一次拿全：自身属性给配额，子项属性给 OC-Checksum。
      // 这一步失败（含认证失败）才算「连不上」，与用户点开文件夹列表的判定一致。
      final rootXml = await propfind('');

      final capabilities = CapabilityProbe.parse(
        allow: allow,
        dav: dav,
        server: server,
        rootXml: rootXml,
      );
      // 能力判定（尤其 canWrite）完全依赖这两个头，出问题时必须能回看原文。
      AppLogger.instance.debug('webdav', 'probe', {
        'allow': allow,
        'dav': dav,
        'server': server,
        'canWrite': capabilities.canWrite,
      });
      _capabilities = capabilities;
      return capabilities;
    });
  }

  /// 建目录：父级缺失时先补齐，与本地后端 `create(recursive: true)` 行为一致。
  /// 单层 MKCOL 在父级不存在时会 409，界面上的「新建文件夹」不会触发，
  /// 但 CLI/恢复流程里常从零建整条路径，这里统一兜住。
  @override
  Future<void> mkdir(String path) => ensureDirectory(path);

  Future<void> ensureDirectory(String path) async {
    var current = '';
    for (final segment in WebDavPath.split(path)) {
      current = current.isEmpty ? segment : '$current/$segment';
      if (_ensuredDirectories.contains(current)) continue;
      await _mkdirOne(current);
      _ensuredDirectories.add(current);
    }
  }

  Future<void> _mkdirOne(String path) async {
    return _guard(() async {
      final response = await _send('MKCOL', _uri(path, trailingSlash: true));
      if (response.statusCode == HttpStatus.methodNotAllowed) {
        await response.drain<void>();
        return;
      }
      await _ensure(response, path, {200, 201, 204});
    });
  }

  /// 目录被删/移走后必须让「已建目录」缓存失效，否则后续 PUT 会跳过 MKCOL
  /// 直接撞 409（父级已不存在）。
  void _forgetDirectory(String path) {
    if (path.isEmpty) {
      _ensuredDirectories.clear();
      return;
    }
    final prefix = '$path/';
    _ensuredDirectories.removeWhere(
      (ensured) => ensured == path || ensured.startsWith(prefix),
    );
  }

  /// 上传一个可重放的流（字节数由调用方给出）。
  ///
  /// 流可能不可重放，所以这里不重试；本地文件用 [uploadFile]，它能重建读流。
  Future<void> upload(
    String path,
    Stream<List<int>> data, {
    int? length,
    void Function(int doneBytes)? onProgress,
  }) => _putStream(
    path,
    () => data,
    length: length,
    onProgress: onProgress,
    maxAttempts: 1,
  );

  /// 上传本地文件，失败时按「换新连接」重试。
  ///
  /// 大文件最常遇到的失败不是服务端拒绝，而是**复用了已经被服务端关掉的
  /// keep-alive 连接**：请求刚写 body 就收到 RST（`webdav.network` /
  /// `webdav.http`）。这类失败发生在几乎没发出字节的时候，把文件读流重建一次、
  /// 换一条新连接就能过去。PUT 是幂等的，重传不会污染目标文件。
  ///
  /// 已经传了一大半再断的情况不在这里重来：重传一个几百 MB 的文件代价太高，
  /// 交给上层（传输任务的自动重试 / 用户点重试）决定。
  Future<void> uploadFile(
    String path,
    File file, {
    required int length,
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
    int maxAttempts = 3,
  }) => _putStream(
    path,
    file.openRead,
    length: length,
    onProgress: onProgress,
    onSourceChunk: onSourceChunk,
    onSourceRestart: onSourceRestart,
    maxAttempts: maxAttempts,
  );

  /// 流式 PUT 的实现：每次尝试都通过 [open] 取一份新的读流。
  ///
  /// [onSourceChunk] 只在**真正发出**的字节上回调。重试会从头再读一遍，
  /// 因此每次重新开始前必须先发 [onSourceRestart]，让调用方把已累计的摘要
  /// 清零——否则「传了一半断掉 + 重传」会得到一段重复了前半截的错误摘要。
  Future<void> _putStream(
    String path,
    Stream<List<int>> Function() open, {
    required int? length,
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
    int maxAttempts = 1,
  }) {
    return _guard(() async {
      await ensureDirectory(WebDavPath.dirname(path));
      // 流不能重放：先确保基地址已解析，避免把整个文件发到会被重定向的地址。
      await _resolveBase();
      var attempt = 0;
      while (true) {
        attempt++;
        if (attempt > 1) onSourceRestart?.call();
        final watch = Stopwatch()..start();
        var sent = 0;
        var lastProgressLogMs = 0;
        AppLogger.instance.debug('webdav', 'upload.start', {
          'path': path,
          'bytes': length ?? -1,
          'attempt': attempt,
          'maxAttempts': maxAttempts,
          'idleTimeoutMs': config.idleTimeout.inMilliseconds,
        });
        try {
          final request = await _open('PUT', _uri(path));
          request.headers.set(
            HttpHeaders.contentTypeHeader,
            'application/octet-stream',
          );
          if (length != null) request.contentLength = length;
          await request.addStream(
            _counted(_teeSource(open(), onSourceChunk), (done) {
              sent = done;
              onProgress?.call(done);
              // 大文件每 5 秒记一次进度：复现失败时能看出是「一开始就断」
              // 还是「传到某个位置被重置」。
              final ms = watch.elapsedMilliseconds;
              if (ms - lastProgressLogMs >= 5000) {
                lastProgressLogMs = ms;
                AppLogger.instance.debug('webdav', 'upload.progress', {
                  'path': path,
                  'sent': done,
                  'total': length ?? -1,
                  'ms': ms,
                  'attempt': attempt,
                });
              }
            }),
          );
          final response = await request.close();
          AppLogger.instance.debug('webdav', 'upload.response', {
            'path': path,
            'status': response.statusCode,
            'sent': sent,
            'total': length ?? -1,
            'ms': watch.elapsedMilliseconds,
            'attempt': attempt,
          });
          await _ensure(response, path, {200, 201, 204});
          return;
        } on Object catch (error, stack) {
          // 原始异常类型必须记下来：SocketException（连接被重置）和
          // HttpException（响应头都没收到）对应的现场不一样。
          AppLogger.instance.exception(
            'webdav',
            'upload.failed',
            error,
            stack,
            {
              'path': path,
              'type': '${error.runtimeType}',
              'sent': sent,
              'total': length ?? -1,
              'ms': watch.elapsedMilliseconds,
              'attempt': attempt,
            },
          );
          // 只有在「还没怎么发出去就断」时才知道是死连接；服务端明确回的
          // 4xx/5xx 是 AppError，不在这里重试（重试也没用，只会多传一遍）。
          // 暂停/取消已经把客户端关掉了，不能再在它上面重开请求；
          // 否则重试只会撞上「Client is closed」，还把取消渲染成失败。
          final retryable =
              attempt < maxAttempts &&
              sent < _earlyFailureBytes &&
              !_closed &&
              _isTransientWriteFailure(error);
          if (!retryable) rethrow;
          AppLogger.instance.warn('webdav', 'upload.retry', {
            'path': path,
            'attempt': attempt,
            'sent': sent,
            'type': '${error.runtimeType}',
            'delayMs': 300 * attempt,
          });
          await Future<void>.delayed(Duration(milliseconds: 300 * attempt));
        }
      }
    });
  }

  /// 早失败的判定线：发出一小部分就断，基本是死连接；传过大半再断就别重来了。
  static const int _earlyFailureBytes = 1024 * 1024;

  /// 可以靠「换一条新连接」恢复的写失败：套接字被重置 / 连接在响应前被关 /
  /// 建连超时。
  static bool _isTransientWriteFailure(Object error) =>
      error is SocketException ||
      error is HttpException ||
      error is TimeoutException;

  Future<void> download(
    String path,
    StreamSink<List<int>> sink, {
    void Function(int doneBytes)? onProgress,
  }) async {
    return _guard(() async {
      final response = await _send('GET', _uri(path));
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.partialContent) {
        await _throwFor(response, path);
      }
      // 需要按块回调字节数：包一层计数流再交给 addStream，排空语义不变。
      await sink.addStream(
        onProgress == null ? response : _counted(response, onProgress),
      );
    });
  }

  /// 边转发边统计累计字节，供上传进度使用。
  Stream<List<int>> _counted(
    Stream<List<int>> source,
    void Function(int doneBytes) onProgress,
  ) async* {
    var done = 0;
    await for (final chunk in source) {
      done += chunk.length;
      onProgress(done);
      yield chunk;
    }
  }

  /// 把真正发出的字节旁路一份给调用方算摘要。
  ///
  /// 用 `async*` 而不是 `map`：这里必须保证「发出多少就喂多少、顺序一致」，
  /// 下游取消时也不能多喂。
  Stream<List<int>> _teeSource(
    Stream<List<int>> source,
    void Function(List<int> chunk)? onChunk,
  ) async* {
    if (onChunk == null) {
      yield* source;
      return;
    }
    await for (final chunk in source) {
      onChunk(chunk);
      yield chunk;
    }
  }

  Future<List<int>> readFile(String path) async {
    return _guard(() async {
      final response = await _send('GET', _uri(path));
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
      final response = await _send(
        'GET',
        _uri(path),
        headers: {
          HttpHeaders.rangeHeader: 'bytes=$offset-${offset + length - 1}',
        },
      );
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

  /// Range GET：从 [offset] 起读，[end] 是开区间上界（分段下载用）。
  ///
  /// 服务端忽略 Range 时 [RangeStream.resumed] 为 false，拿到的是整份文件。
  @override
  Future<RangeStream> read(String path, {required int offset, int? end}) async {
    return _guard(() async {
      final bounded = end != null;
      final rangeHeader = bounded
          ? 'bytes=$offset-${end - 1}'
          : (offset > 0 ? 'bytes=$offset-' : null);
      final response = await _send(
        'GET',
        _uri(path),
        headers: rangeHeader == null
            ? null
            : {
                HttpHeaders.rangeHeader: rangeHeader,
                // 带了 Accept-Encoding 时很多服务器（Apache + mod_deflate）
                // 会直接忽略 Range 回 200 全量，断点续传就永远退化成重下。
                // Dart 的 HttpClient 默认会加 gzip，这里必须显式关掉。
                HttpHeaders.acceptEncodingHeader: 'identity',
              },
      );

      if (response.statusCode == HttpStatus.partialContent) {
        final contentRange = _header(response, HttpHeaders.contentRangeHeader);
        AppLogger.instance.debug('webdav', 'range.accepted', {
          'path': path,
          'offset': offset,
          'end': end ?? -1,
          'contentRange': contentRange,
        });
        return RangeStream(
          resumed: true,
          stream: response,
          totalBytes: _totalFromContentRange(contentRange),
        );
      }
      if (response.statusCode != HttpStatus.ok) {
        await _throwFor(response, path);
      }
      if (rangeHeader != null) {
        // 服务端忽略 Range 是合法行为，但要留痕：否则「续传/分段没生效」
        // 只能靠猜。
        AppLogger.instance.warn('webdav', 'range.ignored', {
          'path': path,
          'offset': offset,
          'end': end ?? -1,
          'status': response.statusCode,
        });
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
      final response = await _send(
        'MOVE',
        _uri(from),
        headers: {
          'Destination': _uri(to).toString(),
          'Overwrite': 'T',
          ...?headers,
        },
      );
      await _ensure(response, from, {200, 201, 204});
      // 源没了、目标多了一棵新树，两边的缓存都不能再信。
      _forgetDirectory(from);
      _forgetDirectory(to);
    });
  }

  /// 服务端复制（`COPY`）：集合会整棵复制，不经过本地。
  Future<void> copy(String from, String to) async {
    return _guard(() async {
      final response = await _send(
        'COPY',
        _uri(from),
        headers: {
          'Destination': _uri(to).toString(),
          'Overwrite': 'T',
          // 目录默认是 Depth: infinity，显式写出来免得部分服务端按 0 处理。
          'Depth': 'infinity',
        },
      );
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
      await _resolveBase();
      final watch = Stopwatch()..start();
      var sent = 0;
      AppLogger.instance.debug('webdav', 'chunk.put.start', {
        'path': path,
        'bytes': length,
      });
      try {
        final request = await _open('PUT', _uri(path));
        request.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/octet-stream',
        );
        headers?.forEach(request.headers.set);
        request.contentLength = length;
        await request.addStream(_counted(data, (done) => sent = done));
        final response = await request.close();
        AppLogger.instance.debug('webdav', 'chunk.put.response', {
          'path': path,
          'status': response.statusCode,
          'sent': sent,
          'total': length,
          'ms': watch.elapsedMilliseconds,
        });
        await _ensure(response, path, {200, 201, 204});
      } on Object catch (error, stack) {
        AppLogger.instance.exception(
          'webdav',
          'chunk.put.failed',
          error,
          stack,
          {
            'path': path,
            'type': '${error.runtimeType}',
            'sent': sent,
            'total': length,
            'ms': watch.elapsedMilliseconds,
          },
        );
        rethrow;
      }
    });
  }

  @override
  Future<void> delete(String path) async {
    return _guard(() async {
      final response = await _send('DELETE', _uri(path));
      if (response.statusCode == HttpStatus.notFound) {
        await response.drain<void>();
        _forgetDirectory(path);
        return;
      }
      await _ensure(response, path, {200, 201, 204});
      _forgetDirectory(path);
    });
  }

  void close() {
    if (_closed) return;
    _capabilities = null;
    _http.close(force: true);
    _closed = true;
  }

  /// 暂停/取消：关掉客户端，并记下这是主动中断，让随后落到旧客户端上的
  /// 在途请求以 cancelled 收尾，而不是裸 StateError。
  void abort() {
    _aborted = true;
    close();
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
    } on StateError catch (error) {
      // 主动中断后旧客户端上的请求会撞上已关闭的 HttpClient；按取消收尾，
      // 不能让进度页把「暂停」显示成运行失败。
      if (_aborted && error.message.contains('Client is closed')) {
        throw const AppError(AppErrorCategory.cancelled, code: 'run.cancelled');
      }
      rethrow;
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
    // 错误弹框要能看清服务端到底返回了什么（XML/HTML 字段），最多留 8 KB：
    // 再大就不是「错误说明」而是整页内容了，弹框也翻不动。
    var remaining = 8192;
    await for (final chunk in response) {
      if (chunk.length >= remaining) {
        builder.add(chunk.sublist(0, remaining));
        break;
      }
      builder.add(chunk);
      remaining -= chunk.length;
    }
    // 保留换行与缩进：XML 里的字段、错误码逐行看才清楚；只去掉首尾空白。
    final snippet = utf8
        .decode(builder.takeBytes(), allowMalformed: true)
        .trim();
    throw _mapStatus(
      response.statusCode,
      path,
      snippet,
      retryAfter: _parseRetryAfter(_header(response, 'retry-after')),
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
