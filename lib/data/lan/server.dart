import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:pointycastle/digests/md5.dart';

import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import 'identity.dart';
import 'pairing.dart';
import 'path_guard.dart';
import 'protocol.dart';

/// 局域网接收端 HTTPS 服务（Sync LAN v1）。
///
/// 与设计文档的对应：
/// - 发现/配对/会话：`/info`、`/pair/start`、`/pair/finish`；
/// - 共享根目录沙箱内的文件操作：`/fs/list`、`/fs/mkdir`、`/fs/delete`、`/fs/move`、`/fs/copy`；
/// - 上传：`/fs/upload/begin` → `/fs/upload`（可分段/续传）→ `/fs/upload/complete`
///   （校验总大小与发送端声明的 MD5，**通过才原子发布正式文件**）；
/// - 下载：`/fs/file`（支持 `Range` 续传）。
///
/// 所有配对码、令牌、HMAC 都不写日志；日志只记录事件、错误码与脱敏指纹。
class LanServer {
  LanServer({
    required this.identity,
    required String Function() pairingCodeProvider,
    required String Function() aliasProvider,
    required String Function() platformProvider,
    required String Function() receiveRootProvider,
    DateTime Function()? clock,
  }) : _pairingCode = pairingCodeProvider,
       _alias = aliasProvider,
       _platform = platformProvider,
       _receiveRoot = receiveRootProvider,
       _clock = clock ?? DateTime.now,
       _limiter = LanPairingLimiter(clock: clock);

  final LanIdentity identity;
  final String Function() _pairingCode;
  final String Function() _alias;
  final String Function() _platform;
  final String Function() _receiveRoot;
  final DateTime Function() _clock;
  final LanPairingLimiter _limiter;

  HttpServer? _server;
  int _port = 0;
  bool _running = false;
  final Map<String, _LanSession> _sessions = {};
  final Map<String, _PairChallenge> _challenges = {};
  final Map<String, _UploadSession> _uploads = {};

  /// 正在处理 `upload/begin` 的请求数：防止收尾删空目录时和刚创建的上传撞车。
  int _pendingUploadBegins = 0;

  /// 配对码派生密钥缓存：同一 (指纹, 配对码) 只跑一次 PBKDF2（后台 isolate）。
  final Map<String, Uint8List> _pairingKeys = {};

  Future<Uint8List> _pairingKeyFor(String normalizedCode) async {
    final cacheKey = '${identity.fingerprint}|$normalizedCode';
    final cached = _pairingKeys[cacheKey];
    if (cached != null) return cached;
    final key = await deriveLanPairingKeyAsync(
      normalizedCode,
      identity.fingerprint,
    );
    if (_pairingKeys.length >= 8) _pairingKeys.remove(_pairingKeys.keys.first);
    _pairingKeys[cacheKey] = key;
    return key;
  }

  int get port => _port;
  bool get isRunning => _running;

  Future<int> start({int preferredPort = lanDefaultPort}) async {
    await stop();
    final context = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(identity.certificatePem))
      ..usePrivateKeyBytes(utf8.encode(identity.privateKeyPem));
    HttpServer server;
    try {
      server = await HttpServer.bindSecure(
        InternetAddress.anyIPv4,
        preferredPort,
        context,
        shared: false,
      );
    } on SocketException {
      // 首选端口被占用：退让到系统分配的空闲端口，实际端口随公告与 /info 走。
      server = await HttpServer.bindSecure(
        InternetAddress.anyIPv4,
        0,
        context,
        shared: false,
      );
      AppLogger.instance.warn('lan', 'server.portFallback', {
        'preferred': preferredPort,
        'actual': server.port,
      });
    }
    _server = server;
    _port = server.port;
    _running = true;
    server.listen(
      (request) => unawaited(_handle(request)),
      onError: (Object error) {
        AppLogger.instance.debug('lan', 'server.listenError', {
          'error': '$error',
        });
      },
    );
    await _cleanupStaleTemp();
    AppLogger.instance.info('lan', 'server.started', {
      'port': _port,
      'fingerprint': identity.shortFingerprint,
    });
    return _port;
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _running = false;
    if (server != null) {
      try {
        await server.close(force: true);
      } on Object {
        // 已关闭。
      }
    }
    _sessions.clear();
    _challenges.clear();
    _uploads.clear();
    _limiter.reset();
    await _maybeRemoveTempDir();
  }

  /// 配对码变更 / 接收开关关闭时调用：让全部会话与未完成挑战立即失效。
  void invalidateSessions() {
    _sessions.clear();
    _challenges.clear();
    _uploads.clear();
    _limiter.reset();
  }

  // -------------------------------------------------------------------------
  // 路由
  // -------------------------------------------------------------------------

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      final path = request.uri.path;
      if (!path.startsWith(lanApiPrefix)) {
        await _json(response, 404, _errorBody(lanErrNotFound));
        return;
      }
      final route = path.substring(lanApiPrefix.length);
      final method = request.method.toUpperCase();
      if (method == 'GET' && route == '/info') {
        await _json(response, 200, _infoJson());
        return;
      }
      if (method == 'POST' && route == '/pair/start') {
        await _handlePairStart(request, response);
        return;
      }
      if (method == 'POST' && route == '/pair/finish') {
        await _handlePairFinish(request, response);
        return;
      }
      if (route == '/fs/file' && method == 'GET') {
        _authorize(request);
        await _handleDownload(request, response);
        return;
      }
      if (route == '/fs/upload' && method == 'PUT') {
        _authorize(request);
        await _handleUploadPut(request, response);
        return;
      }
      if (route.startsWith('/fs/')) {
        _authorize(request);
        switch ((method, route)) {
          case ('GET', '/fs/list'):
            await _handleList(request, response);
            return;
          case ('POST', '/fs/mkdir'):
            await _handleMkdir(request, response);
            return;
          case ('POST', '/fs/delete'):
            await _handleDelete(request, response);
            return;
          case ('POST', '/fs/move'):
            await _handleMove(request, response);
            return;
          case ('POST', '/fs/copy'):
            await _handleCopy(request, response);
            return;
          case ('POST', '/fs/upload/begin'):
            await _handleUploadBegin(request, response);
            return;
          case ('POST', '/fs/upload/complete'):
            await _handleUploadComplete(request, response);
            return;
        }
      }
      await _json(response, 404, _errorBody(lanErrNotFound));
    } on AppError catch (error) {
      await _respondError(response, error);
    } on Object catch (error, stack) {
      AppLogger.instance.exception(
        'lan',
        'server.requestFailed',
        error,
        stack,
        {'method': request.method, 'path': request.uri.path},
      );
      await _respondError(
        response,
        AppError(
          AppErrorCategory.internal,
          code: lanErrServerUnavailable,
          message: lanDefaultErrorMessage(lanErrServerUnavailable),
        ),
      );
    }
  }

  // -------------------------------------------------------------------------
  // 基础信息 / 认证 / 配对
  // -------------------------------------------------------------------------

  Map<String, dynamic> _infoJson() => {
    'app': lanAppId,
    'protocol': lanProtocolVersion,
    'fingerprint': identity.fingerprint,
    'alias': _alias(),
    'platform': _platform(),
    'port': _port,
    'requiresPairing': true,
    'capabilities': {
      'list': true,
      'mkdir': true,
      'delete': true,
      'move': true,
      'copy': true,
      'rangeDownload': true,
      'resumeUpload': true,
    },
  };

  _LanSession _authorize(HttpRequest request) {
    final header = request.headers.value(HttpHeaders.authorizationHeader);
    if (header == null || !header.startsWith('Bearer ')) {
      throw AppError(
        AppErrorCategory.auth,
        code: lanErrTokenInvalid,
        message: lanDefaultErrorMessage(lanErrTokenInvalid),
      );
    }
    final token = header.substring(7).trim();
    final session = _sessions[token];
    if (session == null || !session.expiresAt.isAfter(_clock())) {
      if (token.isNotEmpty) _sessions.remove(token);
      throw AppError(
        AppErrorCategory.auth,
        code: lanErrTokenInvalid,
        message: lanDefaultErrorMessage(lanErrTokenInvalid),
      );
    }
    return session;
  }

  Future<void> _handlePairStart(
    HttpRequest request,
    HttpResponse response,
  ) async {
    final body = await _readJson(request);
    final senderFingerprint = (body['senderFingerprint'] as String? ?? '')
        .trim();
    final nonceS = (body['nonceS'] as String? ?? '').trim();
    if (senderFingerprint.isEmpty ||
        senderFingerprint.length > 256 ||
        nonceS.isEmpty ||
        nonceS.length > 256) {
      throw AppError(
        AppErrorCategory.config,
        code: lanErrRequestInvalid,
        message: lanDefaultErrorMessage(lanErrRequestInvalid),
      );
    }
    final wait = _limiter.retryAfter(senderFingerprint);
    if (wait != null) throw _lockedError(wait);
    final code = normalizePairingCode(_pairingCode());
    if (!isValidPairingCode(code)) {
      _limiter.recordFailure(senderFingerprint);
      throw AppError(
        AppErrorCategory.auth,
        code: lanErrPairingInvalid,
        message: lanDefaultErrorMessage(lanErrPairingInvalid),
      );
    }
    final key = await _pairingKeyFor(code);
    final nonceR = randomLanToken();
    final proof = lanPairProofReceiver(
      key: key,
      receiverFingerprint: identity.fingerprint,
      senderFingerprint: senderFingerprint,
      nonceS: nonceS,
      nonceR: nonceR,
    );
    final now = _clock();
    _challenges.removeWhere((_, c) => !c.expiresAt.isAfter(now));
    _challenges['$senderFingerprint|$nonceS'] = _PairChallenge(
      nonceR: nonceR,
      expiresAt: now.add(lanPairChallengeTtl),
    );
    await _json(response, 200, {'nonceR': nonceR, 'proof': proof});
  }

  Future<void> _handlePairFinish(
    HttpRequest request,
    HttpResponse response,
  ) async {
    final body = await _readJson(request);
    final senderFingerprint = (body['senderFingerprint'] as String? ?? '')
        .trim();
    final nonceS = (body['nonceS'] as String? ?? '').trim();
    final proof = (body['proof'] as String? ?? '').trim();
    if (senderFingerprint.isEmpty || nonceS.isEmpty || proof.isEmpty) {
      _limiter.recordFailure(senderFingerprint);
      throw AppError(
        AppErrorCategory.auth,
        code: lanErrPairingInvalid,
        message: lanDefaultErrorMessage(lanErrPairingInvalid),
      );
    }
    final wait = _limiter.retryAfter(senderFingerprint);
    if (wait != null) throw _lockedError(wait);
    final challengeKey = '$senderFingerprint|$nonceS';
    final challenge = _challenges.remove(challengeKey);
    final now = _clock();
    if (challenge == null || !challenge.expiresAt.isAfter(now)) {
      _limiter.recordFailure(senderFingerprint);
      throw AppError(
        AppErrorCategory.auth,
        code: lanErrPairingInvalid,
        message: lanDefaultErrorMessage(lanErrPairingInvalid),
      );
    }
    final code = normalizePairingCode(_pairingCode());
    final key = await _pairingKeyFor(code);
    final expected = lanPairProofSender(
      key: key,
      senderFingerprint: senderFingerprint,
      receiverFingerprint: identity.fingerprint,
      nonceS: nonceS,
      nonceR: challenge.nonceR,
    );
    if (!constantTimeEquals(proof, expected)) {
      _limiter.recordFailure(senderFingerprint);
      throw AppError(
        AppErrorCategory.auth,
        code: lanErrPairingInvalid,
        message: lanDefaultErrorMessage(lanErrPairingInvalid),
      );
    }
    _limiter.recordSuccess(senderFingerprint);
    final token = randomLanToken(bytes: 32);
    final expiresAt = now.add(lanSessionTtl);
    _sessions[token] = _LanSession(
      senderFingerprint: senderFingerprint,
      expiresAt: expiresAt,
    );
    await _json(response, 200, {
      'token': token,
      'expiresAt': expiresAt.toUtc().toIso8601String(),
      'alias': _alias(),
      'receiver': {'fingerprint': identity.fingerprint, 'alias': _alias()},
    });
  }

  AppError _lockedError(Duration wait) {
    final seconds = wait.inSeconds < 1 ? 1 : wait.inSeconds;
    return AppError(
      AppErrorCategory.auth,
      code: lanErrPairingLocked,
      message: lanDefaultErrorMessage(lanErrPairingLocked),
      retryAfter: Duration(seconds: seconds),
    );
  }

  // -------------------------------------------------------------------------
  // 目录列表 / 建目录 / 删除 / 移动
  // -------------------------------------------------------------------------

  String _requireRoot() {
    final root = _receiveRoot().trim();
    if (root.isEmpty) {
      throw AppError(
        AppErrorCategory.permission,
        code: lanErrPermission,
        message: lanDefaultErrorMessage(lanErrPermission),
      );
    }
    return root;
  }

  Future<void> _handleList(HttpRequest request, HttpResponse response) async {
    final rel = LanPathGuard.normalize(
      request.uri.queryParameters['path'] ?? '',
      allowEmpty: true,
    );
    final root = _requireRoot();
    final dirPath = await LanPathGuard.existingUnderRoot(root, rel);
    final atVolumeRoot = LanPathGuard.isVolumeRoot(dirPath);
    final entries = <Map<String, dynamic>>[];
    final directory = Directory(dirPath);
    await for (final entity in directory.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (rel.isEmpty && name.toLowerCase() == lanTempDirName) continue;
      // 受保护的操作系统文件/目录（pagefile.sys、System Volume Information 等）
      // 不对局域网对端展示。
      if (LanPathGuard.isProtectedSystemEntry(
        name,
        atVolumeRoot: atVolumeRoot,
      )) {
        continue;
      }
      final type = await FileSystemEntity.type(entity.path, followLinks: false);
      final isDir = type == FileSystemEntityType.directory;
      if (!isDir && type != FileSystemEntityType.file) continue;
      final stat = await entity.stat();
      entries.add({
        'name': name,
        'path': rel.isEmpty ? name : '$rel/$name',
        'isDir': isDir,
        'size': isDir ? 0 : stat.size,
        'mtime': stat.modified.toUtc().toIso8601String(),
      });
    }
    entries.sort((a, b) {
      final aDir = a['isDir'] == true;
      final bDir = b['isDir'] == true;
      if (aDir != bDir) return aDir ? -1 : 1;
      return (a['name'] as String).toLowerCase().compareTo(
        (b['name'] as String).toLowerCase(),
      );
    });
    await _json(response, 200, {'path': rel, 'entries': entries});
  }

  Future<void> _handleMkdir(HttpRequest request, HttpResponse response) async {
    final body = await _readJson(request);
    final rel = LanPathGuard.normalize(
      body['path'] as String? ?? '',
      allowEmpty: false,
    );
    await LanPathGuard.mkdirUnderRoot(_requireRoot(), rel);
    await _json(response, 200, {'ok': true, 'path': rel});
  }

  Future<void> _handleDelete(HttpRequest request, HttpResponse response) async {
    final body = await _readJson(request);
    final rel = LanPathGuard.normalize(
      body['path'] as String? ?? '',
      allowEmpty: false,
    );
    final root = _requireRoot();
    String path;
    try {
      path = await LanPathGuard.existingUnderRoot(root, rel, allowRoot: false);
    } on AppError catch (error) {
      if (error.code == lanErrPathNotFound) {
        // 删除幂等：目标已经不存在视为成功。
        await _json(response, 200, {'ok': true});
        return;
      }
      rethrow;
    }
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.link) {
      throw AppError(
        AppErrorCategory.config,
        code: lanErrPathOutsideRoot,
        message: lanDefaultErrorMessage(lanErrPathOutsideRoot),
      );
    }
    if (type == FileSystemEntityType.directory) {
      await Directory(path).delete(recursive: true);
    } else if (type != FileSystemEntityType.notFound) {
      await File(path).delete();
    }
    await _json(response, 200, {'ok': true});
  }

  Future<void> _handleMove(HttpRequest request, HttpResponse response) async {
    final body = await _readJson(request);
    final from = LanPathGuard.normalize(
      body['from'] as String? ?? '',
      allowEmpty: false,
    );
    final to = LanPathGuard.normalize(
      body['to'] as String? ?? '',
      allowEmpty: false,
    );
    final root = _requireRoot();
    if (from == to) {
      await _json(response, 200, {'ok': true});
      return;
    }
    final source = await LanPathGuard.existingUnderRoot(
      root,
      from,
      allowRoot: false,
    );
    final destination = await LanPathGuard.targetEntryUnderRoot(root, to);
    final destType = await FileSystemEntity.type(
      destination,
      followLinks: false,
    );
    if (destType != FileSystemEntityType.notFound) {
      if (destType == FileSystemEntityType.directory) {
        throw AppError(
          AppErrorCategory.config,
          code: lanErrPathConflict,
          message: to,
        );
      }
      await File(destination).delete();
    }
    await File(source).rename(destination);
    await _json(response, 200, {'ok': true});
  }

  /// 远端页的「复制到」：在接收端根目录内直接复制文件/目录（同名覆盖）。
  Future<void> _handleCopy(HttpRequest request, HttpResponse response) async {
    final body = await _readJson(request);
    final from = LanPathGuard.normalize(
      body['from'] as String? ?? '',
      allowEmpty: false,
    );
    final to = LanPathGuard.normalize(
      body['to'] as String? ?? '',
      allowEmpty: false,
    );
    final root = _requireRoot();
    if (from == to) {
      await _json(response, 200, {'ok': true});
      return;
    }
    final source = await LanPathGuard.existingUnderRoot(
      root,
      from,
      allowRoot: false,
    );
    final sourceAbs = p.normalize(p.absolute(source));
    final destAbs = p.normalize(
      p.absolute(p.joinAll([root, ...to.split('/')])),
    );
    // 源与目标相同、目标在源目录内（自我递归）、或目标是源的祖先目录
    // （覆盖目标会连同源一起删掉）都拒绝。
    if (p.equals(sourceAbs, destAbs) ||
        p.isWithin(sourceAbs, destAbs) ||
        p.isWithin(destAbs, sourceAbs)) {
      throw AppError(
        AppErrorCategory.config,
        code: lanErrPathConflict,
        message: to,
      );
    }
    final sourceType = await FileSystemEntity.type(source, followLinks: false);
    if (sourceType == FileSystemEntityType.link) {
      throw AppError(
        AppErrorCategory.config,
        code: lanErrPathOutsideRoot,
        message: lanDefaultErrorMessage(lanErrPathOutsideRoot),
      );
    }
    if (sourceType != FileSystemEntityType.file &&
        sourceType != FileSystemEntityType.directory) {
      throw AppError(
        AppErrorCategory.config,
        code: lanErrPathNotFound,
        message: from,
      );
    }
    final destination = await LanPathGuard.targetEntryUnderRoot(root, to);
    final destType = await FileSystemEntity.type(
      destination,
      followLinks: false,
    );
    if (destType == FileSystemEntityType.directory) {
      await Directory(destination).delete(recursive: true);
    } else if (destType != FileSystemEntityType.notFound) {
      await File(destination).delete();
    }
    await _copyEntity(source, destination);
    await _json(response, 200, {'ok': true});
  }

  Future<void> _copyEntity(String source, String destination) async {
    final type = await FileSystemEntity.type(source, followLinks: false);
    if (type == FileSystemEntityType.file) {
      await File(destination).parent.create(recursive: true);
      await File(source).copy(destination);
      return;
    }
    if (type != FileSystemEntityType.directory) return;
    await Directory(destination).create(recursive: true);
    await for (final entity in Directory(source).list(followLinks: false)) {
      final childType = await FileSystemEntity.type(
        entity.path,
        followLinks: false,
      );
      // 不跟随符号链接/联接点：避免把共享根外的内容复制/暴露进来。
      if (childType == FileSystemEntityType.link) continue;
      if (childType != FileSystemEntityType.file &&
          childType != FileSystemEntityType.directory) {
        continue;
      }
      await _copyEntity(
        entity.path,
        p.join(destination, p.basename(entity.path)),
      );
    }
  }

  // -------------------------------------------------------------------------
  // 上传：begin → PUT（可续传）→ complete（校验后原子发布）
  // -------------------------------------------------------------------------

  Future<void> _handleUploadBegin(
    HttpRequest request,
    HttpResponse response,
  ) async {
    _pendingUploadBegins++;
    try {
      final body = await _readJson(request);
      final rel = LanPathGuard.normalize(
        body['path'] as String? ?? '',
        allowEmpty: false,
      );
      final size = (body['size'] as num?)?.toInt();
      if (size == null || size < 0) {
        throw AppError(
          AppErrorCategory.config,
          code: lanErrRequestInvalid,
          message: lanDefaultErrorMessage(lanErrRequestInvalid),
        );
      }
      final root = _requireRoot();
      // 先校验目标（父目录会按需创建，遇到链接/冲突直接拒绝）。
      await LanPathGuard.targetFileUnderRoot(root, rel);
      final tempDir = Directory(p.join(root, lanTempDirName));
      await tempDir.create(recursive: true);
      final uploadId = _uploadIdFor(rel, size);
      final session = await _openUpload(uploadId, rel, size, tempDir);
      await _json(response, 200, {
        'uploadId': uploadId,
        'offset': session.received,
      });
    } finally {
      _pendingUploadBegins--;
      // 请求失败（未产生会话）时顺手清掉刚建出来的空临时目录。
      await _maybeRemoveTempDir();
    }
  }

  String _uploadIdFor(String rel, int size) => crypto.sha256
      .convert(utf8.encode('$rel|$size'))
      .toString()
      .substring(0, 24);

  Future<_UploadSession> _openUpload(
    String uploadId,
    String rel,
    int size,
    Directory tempDir,
  ) async {
    final existing = _uploads[uploadId];
    if (existing != null && existing.relPath == rel && existing.size == size) {
      return existing;
    }
    final part = File(p.join(tempDir.path, '$uploadId.part'));
    final meta = File(p.join(tempDir.path, '$uploadId.json'));
    if (await part.exists() && await meta.exists()) {
      try {
        final decoded = jsonDecode(await meta.readAsString());
        if (decoded is Map &&
            decoded['path'] == rel &&
            (decoded['size'] as num?)?.toInt() == size) {
          final length = await part.length();
          if (length <= size) {
            final digest = MD5Digest()..reset();
            if (length > 0) {
              await for (final chunk in part.openRead()) {
                final bytes = chunk is Uint8List
                    ? chunk
                    : Uint8List.fromList(chunk);
                digest.update(bytes, 0, bytes.length);
              }
            }
            final resumed = _UploadSession(
              uploadId: uploadId,
              relPath: rel,
              size: size,
              tempPath: part.path,
              metaPath: meta.path,
              received: length,
              digest: digest,
            );
            _uploads[uploadId] = resumed;
            return resumed;
          }
        }
      } on Object {
        // 续传元数据损坏：丢弃重来。
      }
    }
    for (final file in [part, meta]) {
      try {
        if (await file.exists()) await file.delete();
      } on Object {
        // 忽略。
      }
    }
    await part.writeAsBytes(const <int>[], flush: false);
    await meta.writeAsString(jsonEncode({'path': rel, 'size': size}));
    final session = _UploadSession(
      uploadId: uploadId,
      relPath: rel,
      size: size,
      tempPath: part.path,
      metaPath: meta.path,
      received: 0,
      digest: MD5Digest()..reset(),
    );
    _uploads[uploadId] = session;
    return session;
  }

  Future<void> _handleUploadPut(
    HttpRequest request,
    HttpResponse response,
  ) async {
    final uploadId = request.uri.queryParameters['uploadId'];
    final offset = int.tryParse(request.uri.queryParameters['offset'] ?? '');
    final session = uploadId == null ? null : _uploads[uploadId];
    if (session == null) {
      throw AppError(
        AppErrorCategory.config,
        code: lanErrUploadNotFound,
        message: lanDefaultErrorMessage(lanErrUploadNotFound),
      );
    }
    if (offset == null || offset != session.received) {
      throw AppError(
        AppErrorCategory.conflict,
        code: lanErrUploadOffset,
        message: 'received=${session.received}',
      );
    }
    final handle = await File(session.tempPath).open(mode: FileMode.append);
    try {
      await for (final chunk in request) {
        final bytes = chunk;
        if (bytes.isEmpty) continue;
        if (session.received + bytes.length > session.size) {
          throw AppError(
            AppErrorCategory.integrity,
            code: lanErrUploadIncomplete,
            message: lanDefaultErrorMessage(lanErrUploadIncomplete),
          );
        }
        await handle.writeFrom(bytes);
        session.received += bytes.length;
        session.digest.update(bytes, 0, bytes.length);
      }
    } on Object {
      // 断连时可能写入了半个块：把临时文件截回「已记账」的长度，保证
      // 续传偏移、MD5 状态与磁盘内容三者一致。
      try {
        await handle.truncate(session.received);
      } on Object {
        // 截断失败：丢弃本次上传，下次 begin 从头开始更安全。
        _uploads.remove(session.uploadId);
        await _discardUpload(session, deleteFiles: true);
      }
      rethrow;
    } finally {
      await handle.close();
    }
    await _json(response, 200, {'received': session.received});
  }

  Future<void> _handleUploadComplete(
    HttpRequest request,
    HttpResponse response,
  ) async {
    final body = await _readJson(request);
    final uploadId = (body['uploadId'] as String? ?? '').trim();
    final session = _uploads[uploadId];
    if (session == null) {
      throw AppError(
        AppErrorCategory.config,
        code: lanErrUploadNotFound,
        message: lanDefaultErrorMessage(lanErrUploadNotFound),
      );
    }
    if (session.received != session.size) {
      throw AppError(
        AppErrorCategory.conflict,
        code: lanErrUploadIncomplete,
        message: 'received=${session.received}/${session.size}',
      );
    }
    final declared = (body['md5'] as String? ?? '').trim().toLowerCase();
    final digestBytes = Uint8List(16);
    final digestLength = session.digest.doFinal(digestBytes, 0);
    final actual = _hex(digestBytes.sublist(0, digestLength));
    if (declared.isEmpty || !constantTimeEquals(actual, declared)) {
      await _discardUpload(session, deleteFiles: true);
      AppLogger.instance.warn('lan', 'upload.md5Mismatch', {
        'path': session.relPath,
        'size': session.size,
      });
      throw AppError(
        AppErrorCategory.integrity,
        code: lanErrVerifyMismatch,
        message: lanDefaultErrorMessage(lanErrVerifyMismatch),
      );
    }
    try {
      final target = await LanPathGuard.targetFileUnderRoot(
        _requireRoot(),
        session.relPath,
      );
      final existing = File(target);
      if (await existing.exists()) await existing.delete();
      await File(session.tempPath).rename(target);
    } on Object {
      await _discardUpload(session, deleteFiles: true);
      rethrow;
    }
    try {
      final meta = File(session.metaPath);
      if (await meta.exists()) await meta.delete();
    } on Object {
      // 元数据留给过期清理。
    }
    _uploads.remove(uploadId);
    // 本次上传的 .part 已改名为正式文件、meta 已删：目录空了就收掉，
    // 不让共享根里长期留着空 `.qbackup-tmp`。
    await _maybeRemoveTempDir();
    await _json(response, 200, {'size': session.size, 'md5': actual});
  }

  Future<void> _discardUpload(
    _UploadSession session, {
    required bool deleteFiles,
  }) async {
    _uploads.remove(session.uploadId);
    if (deleteFiles) {
      for (final path in [session.tempPath, session.metaPath]) {
        try {
          final file = File(path);
          if (await file.exists()) await file.delete();
        } on Object {
          // 忽略：过期清理兜底。
        }
      }
    }
    await _maybeRemoveTempDir();
  }

  /// 没有进行中的上传/建会话请求时，若临时目录已空就删掉它；仍有可续传的
  /// `.part` 残留时保留，交给过期清理。
  Future<void> _maybeRemoveTempDir() async {
    if (_uploads.isNotEmpty || _pendingUploadBegins > 0) return;
    await removeLanTempDirIfEmpty(_receiveRoot());
  }

  Future<void> _cleanupStaleTemp() async {
    try {
      final root = _receiveRoot().trim();
      if (root.isEmpty) return;
      final dir = Directory(p.join(root, lanTempDirName));
      if (!await dir.exists()) return;
      final cutoff = _clock().subtract(const Duration(hours: 24));
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        try {
          final stat = await entity.stat();
          if (stat.modified.isBefore(cutoff)) await entity.delete();
        } on Object {
          // 忽略单个文件清理失败。
        }
      }
    } on Object catch (error) {
      AppLogger.instance.debug('lan', 'server.cleanupFailed', {
        'error': '$error',
      });
    }
    await _maybeRemoveTempDir();
  }

  // -------------------------------------------------------------------------
  // 下载（支持单段 Range 续传）
  // -------------------------------------------------------------------------

  Future<void> _handleDownload(
    HttpRequest request,
    HttpResponse response,
  ) async {
    final rel = LanPathGuard.normalize(
      request.uri.queryParameters['path'] ?? '',
      allowEmpty: false,
    );
    final filePath = await LanPathGuard.existingUnderRoot(
      _requireRoot(),
      rel,
      allowRoot: false,
    );
    final type = await FileSystemEntity.type(filePath, followLinks: false);
    if (type != FileSystemEntityType.file) {
      throw AppError(
        AppErrorCategory.config,
        code: lanErrPathNotFound,
        message: rel,
      );
    }
    final file = File(filePath);
    final total = await file.length();
    final modified = await file.lastModified();
    var start = 0;
    var end = total - 1;
    var partial = false;
    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    if (rangeHeader != null && rangeHeader.trim().isNotEmpty) {
      final match = RegExp(r'^bytes=(\d+)-(\d*)$')
          .firstMatch(rangeHeader.trim());
      if (match == null) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
        await response.close();
        return;
      }
      start = int.tryParse(match.group(1)!) ?? 0;
      if (start >= total) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
        await response.close();
        return;
      }
      if (match.group(2) != null && match.group(2)!.isNotEmpty) {
        final parsedEnd = int.tryParse(match.group(2)!) ?? end;
        end = parsedEnd < total ? parsedEnd : total - 1;
      }
      if (end < start) end = total - 1;
      partial = true;
    }
    response.statusCode = partial ? HttpStatus.partialContent : HttpStatus.ok;
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    response.headers.set(
      HttpHeaders.contentTypeHeader,
      'application/octet-stream',
    );
    response.headers.set('x-qbackup-mtime', modified.toUtc().toIso8601String());
    response.headers.set('x-qbackup-size', '$total');
    if (total == 0) {
      response.headers.contentLength = 0;
      await response.close();
      return;
    }
    if (partial) {
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/$total',
      );
    }
    response.headers.contentLength = end - start + 1;
    try {
      await response.addStream(file.openRead(start, end + 1));
      await response.close();
    } on Object catch (error) {
      // 客户端主动断开/断网很常见，不当服务端错误刷日志。
      AppLogger.instance.debug('lan', 'download.aborted', {
        'path': rel,
        'error': '$error',
      });
      try {
        await response.close();
      } on Object {
        // 连接已关闭。
      }
    }
  }

  // -------------------------------------------------------------------------
  // 工具
  // -------------------------------------------------------------------------

  Future<Map<String, dynamic>> _readJson(HttpRequest request) async {
    try {
      final text = await utf8.decoder.bind(request).join();
      if (text.trim().isEmpty) return <String, dynamic>{};
      final decoded = jsonDecode(text);
      if (decoded is Map) return decoded.cast<String, dynamic>();
    } on Object {
      // 落到下面统一报请求无效。
    }
    throw AppError(
      AppErrorCategory.config,
      code: lanErrRequestInvalid,
      message: lanDefaultErrorMessage(lanErrRequestInvalid),
    );
  }

  Map<String, dynamic> _errorBody(
    String code, {
    String? message,
    int? retryAfter,
  }) => {
    'error': {
      'code': code,
      if (message != null && message.trim().isNotEmpty) 'message': message,
      'retryAfter': ?retryAfter,
    },
  };

  Future<void> _respondError(HttpResponse response, AppError error) async {
    final code = error.code ?? lanErrServerUnavailable;
    final status = _statusFor(error);
    if (status == 429 && error.retryAfter != null) {
      response.headers.set(
        HttpHeaders.retryAfterHeader,
        '${error.retryAfter!.inSeconds < 1 ? 1 : error.retryAfter!.inSeconds}',
      );
    }
    try {
      await _json(
        response,
        status,
        _errorBody(
          code,
          message: error.message,
          retryAfter: error.retryAfter == null
              ? null
              : (error.retryAfter!.inSeconds < 1
                    ? 1
                    : error.retryAfter!.inSeconds),
        ),
      );
    } on Object {
      // 响应已经发出/连接已断开：忽略。
    }
  }

  int _statusFor(AppError error) => switch (error.code) {
    lanErrPairingInvalid || lanErrTokenInvalid => 401,
    lanErrPairingLocked => 429,
    lanErrPermission => 403,
    lanErrPathNotFound || lanErrUploadNotFound || lanErrNotFound => 404,
    lanErrPathConflict ||
    lanErrUploadOffset ||
    lanErrUploadIncomplete ||
    lanErrTargetBusy => 409,
    lanErrVerifyMismatch => 422,
    lanErrDiskFull => 507,
    lanErrProtocolUnsupported || lanErrRequestInvalid => 400,
    lanErrPathOutsideRoot => 400,
    _ => 500,
  };

  Future<void> _json(
    HttpResponse response,
    int status,
    Map<String, dynamic> body,
  ) async {
    response.statusCode = status;
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(body));
    await response.close();
  }

  static String _hex(List<int> bytes) {
    final buffer = StringBuffer();
    for (final byte in bytes) {
      buffer.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }
}

/// 删除共享根下已空的 `.qbackup-tmp` 临时目录；还有文件时保留。
///
/// 局域网同步正常完成后不应在接收端（尤其是 Windows 的 `D://` 根）留下
/// 空临时文件夹；目录里仍有未完成上传的 `.part`/`.json` 时保留给续传。
Future<void> removeLanTempDirIfEmpty(String rootPath) async {
  try {
    final root = rootPath.trim();
    if (root.isEmpty) return;
    final dir = Directory(p.join(root, lanTempDirName));
    if (!await dir.exists()) return;
    await for (final _ in dir.list(followLinks: false)) {
      return;
    }
    await dir.delete();
  } on Object {
    // 并发创建/删除导致目录非空或已不存在：交给后续收尾。
  }
}

class _LanSession {
  _LanSession({required this.senderFingerprint, required this.expiresAt});

  final String senderFingerprint;
  final DateTime expiresAt;
}

class _PairChallenge {
  _PairChallenge({required this.nonceR, required this.expiresAt});

  final String nonceR;
  final DateTime expiresAt;
}

class _UploadSession {
  _UploadSession({
    required this.uploadId,
    required this.relPath,
    required this.size,
    required this.tempPath,
    required this.metaPath,
    required this.received,
    required this.digest,
  });

  final String uploadId;
  final String relPath;
  final int size;
  final String tempPath;
  final String metaPath;
  int received;
  final MD5Digest digest;
}
