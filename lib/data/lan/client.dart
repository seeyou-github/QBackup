import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/digests/md5.dart';

import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/models/remote.dart';
import '../../domain/models/remote_entry.dart';
import '../../domain/services/remote_service.dart';
import 'discovery.dart';
import 'identity.dart';
import 'pairing.dart';
import 'protocol.dart';

/// 解析成功并校验过指纹的接收端端点与基础信息。
class LanInfo {
  const LanInfo({
    required this.fingerprint,
    required this.alias,
    required this.platform,
    required this.port,
    required this.protocol,
  });

  final String fingerprint;
  final String alias;
  final String platform;
  final int port;
  final int protocol;
}

/// 局域网客户端：端点解析（按指纹找设备）、配对换令牌、文件接口调用。
///
/// IP 变化自愈的关键：
/// - 会话按「远端配置 id + 配对码密文」缓存；网络类错误会丢掉会话，下一次
///   重试由端点解析器重新找设备（在线表 → 缓存地址直连 → 重新发现）并重新配对；
/// - 任何业务请求收到 `lan.token.invalid` 时，自动重新配对一次再重试。
class LanClient {
  LanClient({
    required this._locator,
    required this._identityProvider,
    required this._aliasProvider,
    required this._platformProvider,
    this.onDeviceResolved,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final LanDeviceLocator _locator;
  final Future<LanIdentity> Function() _identityProvider;
  final String Function() _aliasProvider;
  final String Function() _platformProvider;

  /// 解析/配对成功后回写设备档案（最新地址、实时名称）。
  final Future<void> Function(
    String remoteId,
    String host,
    int port,
    String alias,
  )?
  onDeviceResolved;
  final DateTime Function() _clock;

  final Map<String, _ClientSession> _sessions = {};

  /// 派生密钥缓存：同一 (接收端指纹, 配对码) 只跑一次 PBKDF2（后台 isolate）。
  final Map<String, Uint8List> _pairingKeys = {};
  final Set<_PinnedClient> _activeClients = {};
  int _activeTransfers = 0;

  bool get hasActiveTransfers => _activeTransfers > 0;

  /// 强制中断在途请求（暂停/取消）：关闭全部连接并丢掉会话。
  void abortAll() {
    final clients = _activeClients.toList(growable: false);
    _activeClients.clear();
    for (final item in clients) {
      try {
        item.close();
      } on Object {
        // 已关闭。
      }
    }
    _sessions.clear();
  }

  // -------------------------------------------------------------------------
  // 预检：寻找 + 配对
  // -------------------------------------------------------------------------

  /// 执行前准备：寻找设备、校验指纹与协议、配对、确认能力。
  ///
  /// 已有未过期会话时只做一次轻量 `/info` 确认设备仍在线，不重新配对：
  /// 进入差异页/刷新预览会反复调用这里，每次重跑 PBKDF2 会让界面卡顿。
  /// `/info` 失败（IP 变了/设备下线）再清会话走完整「寻找 + 配对」。
  Future<void> prepare(
    RemoteConfig cfg, {
    void Function(LanStage stage)? onStage,
    bool forcePair = false,
  }) async {
    onStage?.call(LanStage.searching);
    final lan = cfg.lan;
    final fingerprint = lan?.fingerprint.trim() ?? '';
    if (!forcePair && lan != null && fingerprint.isNotEmpty) {
      final existing = _sessions[_sessionKey(cfg)];
      if (existing != null && existing.expiresAt.isAfter(_clock())) {
        try {
          await _fetchInfo(
            host: existing.host,
            port: existing.port,
            expectedFingerprint: fingerprint,
            timeout: const Duration(milliseconds: 1500),
          );
          onStage?.call(LanStage.found);
          onStage?.call(LanStage.ready);
          return;
        } on Object {
          _sessions.remove(_sessionKey(cfg));
        }
      }
    }
    await _ensureSession(cfg, forcePair: true, onStage: onStage);
    onStage?.call(LanStage.ready);
  }

  Future<_ClientSession> _ensureSession(
    RemoteConfig cfg, {
    bool forcePair = false,
    void Function(LanStage stage)? onStage,
  }) async {
    final lan = cfg.lan;
    if (lan == null || lan.fingerprint.trim().isEmpty) {
      throw const AppError(
        AppErrorCategory.config,
        code: 'remote.notFound',
        message: 'LAN remote target is not configured',
      );
    }
    final code = normalizePairingCode(lan.pairingCode);
    if (!isValidPairingCode(code)) {
      throw AppError(
        AppErrorCategory.config,
        code: lanErrPairingCodeMissing,
        message: lanDefaultErrorMessage(lanErrPairingCodeMissing),
      );
    }
    final key = _sessionKey(cfg);
    final now = _clock();
    final existing = _sessions[key];
    if (!forcePair && existing != null && existing.expiresAt.isAfter(now)) {
      return existing;
    }
    _sessions.remove(key);
    final identity = await _identityProvider();
    final resolved = await _resolveEndpoint(
      cfg,
      onFound: () => onStage?.call(LanStage.found),
    );
    final info = resolved.info;
    if (info.protocol != lanProtocolVersion) {
      throw AppError(
        AppErrorCategory.config,
        code: lanErrProtocolUnsupported,
        message: lanDefaultErrorMessage(lanErrProtocolUnsupported),
      );
    }
    await _safeDeviceResolved(cfg.id, resolved.host, resolved.port, info.alias);
    onStage?.call(LanStage.pairing);
    final pinned = _createPinned(
      lan.fingerprint,
      connectionTimeout: const Duration(seconds: 5),
    );
    final keyId = '${lan.fingerprint}|$code';
    var pairingKey = _pairingKeys[keyId];
    if (pairingKey == null) {
      pairingKey = await deriveLanPairingKeyAsync(code, lan.fingerprint);
      if (_pairingKeys.length >= 8) {
        _pairingKeys.remove(_pairingKeys.keys.first);
      }
      _pairingKeys[keyId] = pairingKey;
    }
    try {
      final nonceS = randomLanToken();
      final start = await _jsonCall(
        pinned,
        resolved.host,
        resolved.port,
        'POST',
        '/pair/start',
        body: {
          'senderFingerprint': identity.fingerprint,
          'senderAlias': _aliasProvider(),
          'senderPlatform': _platformProvider(),
          'nonceS': nonceS,
        },
        timeout: const Duration(seconds: 10),
      );
      final nonceR = (start['nonceR'] as String? ?? '').trim();
      final proofR = (start['proof'] as String? ?? '').trim();
      if (nonceR.isEmpty || proofR.isEmpty) {
        throw AppError(
          AppErrorCategory.auth,
          code: lanErrPairingInvalid,
          message: lanDefaultErrorMessage(lanErrPairingInvalid),
        );
      }
      final expectedR = lanPairProofReceiver(
        key: pairingKey,
        receiverFingerprint: lan.fingerprint,
        senderFingerprint: identity.fingerprint,
        nonceS: nonceS,
        nonceR: nonceR,
      );
      if (!constantTimeEquals(proofR, expectedR)) {
        throw AppError(
          AppErrorCategory.auth,
          code: lanErrPairingInvalid,
          message: lanDefaultErrorMessage(lanErrPairingInvalid),
        );
      }
      final proofS = lanPairProofSender(
        key: pairingKey,
        senderFingerprint: identity.fingerprint,
        receiverFingerprint: lan.fingerprint,
        nonceS: nonceS,
        nonceR: nonceR,
      );
      final finish = await _jsonCall(
        pinned,
        resolved.host,
        resolved.port,
        'POST',
        '/pair/finish',
        body: {
          'senderFingerprint': identity.fingerprint,
          'nonceS': nonceS,
          'proof': proofS,
        },
        timeout: const Duration(seconds: 10),
      );
      final token = (finish['token'] as String? ?? '').trim();
      if (token.isEmpty) {
        throw AppError(
          AppErrorCategory.auth,
          code: lanErrPairingInvalid,
          message: lanDefaultErrorMessage(lanErrPairingInvalid),
        );
      }
      final expiresAt =
          DateTime.tryParse(finish['expiresAt'] as String? ?? '')?.toUtc() ??
          _clock().toUtc().add(lanSessionTtl);
      final alias = (finish['alias'] as String? ?? info.alias).trim();
      final session = _ClientSession(
        host: resolved.host,
        port: resolved.port,
        token: token,
        expiresAt: expiresAt,
      );
      _sessions[key] = session;
      await _safeDeviceResolved(cfg.id, resolved.host, resolved.port, alias);
      AppLogger.instance.info('lan', 'pair.succeeded', {
        'remote': cfg.name,
        'fingerprint': lan.fingerprint.length > 8
            ? lan.fingerprint.substring(0, 8)
            : lan.fingerprint,
        'endpoint': '${resolved.host}:${resolved.port}',
      });
      return session;
    } finally {
      _closePinned(pinned);
    }
  }

  Future<void> _safeDeviceResolved(
    String remoteId,
    String host,
    int port,
    String alias,
  ) async {
    final callback = onDeviceResolved;
    if (callback == null) return;
    try {
      await callback(remoteId, host, port, alias);
    } on Object catch (error) {
      AppLogger.instance.debug('lan', 'deviceResolved.persistFailed', {
        'error': '$error',
      });
    }
  }

  /// 按设备指纹找当前可用端点。
  ///
  /// 顺序：在线发现表 → 档案缓存 host:port 直连 → 立即 probe 重新发现
  /// （等最多 5 秒）→ 同名不同指纹提示身份变化 → 找不到指名报错。
  Future<({String host, int port, LanInfo info})> _resolveEndpoint(
    RemoteConfig cfg, {
    void Function()? onFound,
  }) async {
    final lan = cfg.lan!;
    final fingerprint = lan.fingerprint.trim();
    final displayName = cfg.name.trim().isNotEmpty
        ? cfg.name.trim()
        : (lan.alias.trim().isNotEmpty ? lan.alias.trim() : '局域网设备');
    final tried = <String>{};
    AppError? lastTlsError;

    Future<({String host, int port, LanInfo info})?> tryEndpoint(
      String host,
      int port,
      Duration timeout, {
      bool respectTried = true,
    }) async {
      final key = '$host:$port';
      if (respectTried && !tried.add(key)) return null;
      try {
        final info = await _fetchInfo(
          host: host,
          port: port,
          expectedFingerprint: fingerprint,
          timeout: timeout,
        );
        if (info.fingerprint != fingerprint) return null;
        return (host: host, port: port, info: info);
      } on AppError catch (error) {
        if (error.category == AppErrorCategory.tls) lastTlsError = error;
        return null;
      }
    }

    // 1) 在线发现表（最近 15 秒内见过），先验一次 /info 再用。
    for (final device in _locator.currentDevices) {
      if (device.fingerprint != fingerprint) continue;
      final hit = await tryEndpoint(
        device.host,
        device.port,
        const Duration(seconds: 2),
      );
      if (hit != null) {
        onFound?.call();
        return hit;
      }
    }

    // 2) 档案里上次成功的地址：IP 没变时比广播更快。
    final cachedHost = lan.host;
    final cachedPort = lan.port;
    if (cachedHost != null &&
        cachedHost.trim().isNotEmpty &&
        cachedPort != null &&
        cachedPort > 0) {
      final hit = await tryEndpoint(
        cachedHost.trim(),
        cachedPort,
        const Duration(milliseconds: 1500),
      );
      if (hit != null) {
        onFound?.call();
        return hit;
      }
    }

    // 3) 重新发现（IP 变了 / 切网）：立刻探测，并且只认「探测之后」收到的
    //    新公告——在线表里的旧地址可能还没过期，不能拿它直接返回。
    final probeStartedAt = _clock();
    await _locator.probeNow();
    final discovered = await _locator.waitForDevice(
      fingerprint,
      timeout: const Duration(seconds: 5),
      newerThan: probeStartedAt,
    );
    if (discovered != null) {
      for (final device in _locator.currentDevices) {
        if (device.fingerprint != fingerprint) continue;
        final hit = await tryEndpoint(
          device.host,
          device.port,
          const Duration(seconds: 2),
          respectTried: false,
        );
        if (hit != null) {
          onFound?.call();
          return hit;
        }
      }
      final direct = await tryEndpoint(
        discovered.host,
        discovered.port,
        const Duration(seconds: 2),
        respectTried: false,
      );
      if (direct != null) {
        onFound?.call();
        return direct;
      }
    }

    // 4) 只发现同名设备但指纹不同：多半是对方重装/换机。
    final sameName = _locator.currentDevices.where(
      (device) =>
          device.fingerprint != fingerprint &&
          (device.alias == displayName ||
              device.alias == cfg.name ||
              device.alias == lan.alias),
    );
    if (sameName.isNotEmpty) {
      throw AppError(
        AppErrorCategory.config,
        code: lanErrIdentityChanged,
        message: '发现同名设备“$displayName”，但设备身份已变化（可能重装或更换了设备）。请到任务编辑里重新选择目标设备。',
      );
    }
    if (lastTlsError != null) throw lastTlsError!;
    throw AppError(
      AppErrorCategory.network,
      code: lanErrDeviceNotFound,
      message:
          '未在局域网中找到“$displayName”。请确认两台设备连接同一网络（同一 Wi‑Fi/路由器），并在接收端打开本应用且开启“设置 → 局域网 → 允许局域网设备连接”。',
    );
  }

  Future<LanInfo> _fetchInfo({
    required String host,
    required int port,
    required String expectedFingerprint,
    required Duration timeout,
  }) async {
    final pinned = _createPinned(
      expectedFingerprint,
      connectionTimeout: timeout,
    );
    try {
      final json = await _jsonCall(
        pinned,
        host,
        port,
        'GET',
        '/info',
        timeout: timeout,
      );
      final info = LanInfo(
        fingerprint: (json['fingerprint'] as String? ?? '').trim(),
        alias: (json['alias'] as String? ?? '').trim(),
        platform: (json['platform'] as String? ?? '').trim(),
        port: (json['port'] as num?)?.toInt() ?? port,
        protocol: (json['protocol'] as num?)?.toInt() ?? 0,
      );
      if (info.fingerprint != expectedFingerprint) {
        throw AppError(
          AppErrorCategory.tls,
          code: lanErrTlsFingerprintMismatch,
          message: lanDefaultErrorMessage(lanErrTlsFingerprintMismatch),
        );
      }
      return info;
    } finally {
      _closePinned(pinned);
    }
  }

  // -------------------------------------------------------------------------
  // 文件系统接口
  // -------------------------------------------------------------------------

  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) =>
      _mapErrors(() async {
        return _withSession(cfg, (pinned, session) async {
          final json = await _jsonCall(
            pinned,
            session.host,
            session.port,
            'GET',
            '/fs/list',
            query: {'path': path},
            token: session.token,
          );
          final raw = json['entries'];
          if (raw is! List) return const <RemoteEntry>[];
          final entries = <RemoteEntry>[];
          for (final item in raw) {
            if (item is! Map) continue;
            final entry = _entryFromJson(item.cast<String, dynamic>());
            if (entry != null) entries.add(entry);
          }
          return entries;
        });
      });

  Future<void> mkdir(RemoteConfig cfg, String path) => _mapErrors(() async {
    await _withSession(cfg, (pinned, session) async {
      await _jsonCall(
        pinned,
        session.host,
        session.port,
        'POST',
        '/fs/mkdir',
        body: {'path': path},
        token: session.token,
      );
    });
  });

  Future<void> delete(RemoteConfig cfg, String path) => _mapErrors(() async {
    await _withSession(cfg, (pinned, session) async {
      await _jsonCall(
        pinned,
        session.host,
        session.port,
        'POST',
        '/fs/delete',
        body: {'path': path},
        token: session.token,
      );
    });
  });

  Future<void> move(RemoteConfig cfg, String from, String to) =>
      _mapErrors(() async {
        await _withSession(cfg, (pinned, session) async {
          await _jsonCall(
            pinned,
            session.host,
            session.port,
            'POST',
            '/fs/move',
            body: {'from': from, 'to': to},
            token: session.token,
          );
        });
      });

  /// 删除目标远端路径文件夹内残留的 `.qbackup-tmp`（同步任务开始前调用）。
  Future<void> cleanupTemp(RemoteConfig cfg, String path) =>
      _mapErrors(() async {
        await _withSession(cfg, (pinned, session) async {
          await _jsonCall(
            pinned,
            session.host,
            session.port,
            'POST',
            '/fs/cleanup-temp',
            body: {'path': path},
            token: session.token,
            timeout: const Duration(seconds: 15),
          );
        });
      });

  /// 远端页的「复制到」：服务端根内复制，不经过本机中转。
  Future<void> copy(RemoteConfig cfg, String from, String to) =>
      _mapErrors(() async {
        await _withSession(cfg, (pinned, session) async {
          await _jsonCall(
            pinned,
            session.host,
            session.port,
            'POST',
            '/fs/copy',
            body: {'from': from, 'to': to},
            token: session.token,
            // 目录复制在接收端可能耗时较长（大目录/慢盘）。
            timeout: const Duration(minutes: 5),
          );
        });
      });

  RemoteEntry? _entryFromJson(Map<String, dynamic> json) {
    final path = (json['path'] as String? ?? json['name'] as String? ?? '')
        .trim();
    if (path.isEmpty) return null;
    final isDir = json['isDir'] == true;
    final size = (json['size'] as num?)?.toInt() ?? 0;
    final modified = DateTime.tryParse(json['mtime'] as String? ?? '')?.toUtc();
    return RemoteEntry(
      path: path,
      isDirectory: isDir,
      size: isDir ? 0 : size,
      modified: modified,
    );
  }

  // -------------------------------------------------------------------------
  // 上传：begin → PUT（可续传）→ complete（接收端校验 MD5 才发布）
  // -------------------------------------------------------------------------

  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
    RemoteUploadBatch? batch,
  }) async {
    final done = _upload(
      cfg,
      localPath,
      remotePath,
      onProgress: onProgress,
      onSourceChunk: onSourceChunk,
      onSourceRestart: onSourceRestart,
      batch: batch,
    );
    _trackProject(done);
    return TransferHandle(
      remotePath: remotePath,
      localPath: localPath,
      done: done,
    );
  }

  Future<void> _upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
    RemoteUploadBatch? batch,
  }) async {
    final int size;
    try {
      size = await File(localPath).length();
    } on FileSystemException catch (error) {
      throw AppError(
        AppErrorCategory.disk,
        code: 'lan.localIo',
        message: error.message,
      );
    }
    for (var attempt = 0; attempt < 2; attempt++) {
      _ClientSession? session;
      _PinnedClient? pinned;
      try {
        session = await _ensureSession(cfg, forcePair: attempt > 0);
        pinned = _createPinned(
          cfg.lan!.fingerprint,
          connectionTimeout: const Duration(seconds: 10),
        );
        final begin = await _jsonCall(
          pinned,
          session.host,
          session.port,
          'POST',
          '/fs/upload/begin',
          token: session.token,
          body: {
            'path': remotePath,
            'size': size,
            // 批次信息让接收端在进度页把这条上传归成一条任务；长度在发送端
            // 先截断，接收端会再按上限校验。
            if (batch != null) ...{
              'taskId': _clip(batch.id, 128),
              'taskLabel': _clip(batch.label, 200),
              'taskTotalFiles': batch.totalFiles,
              'taskTotalBytes': batch.totalBytes,
              'taskRoot': _clip(batch.targetDir, 1024),
            },
          },
        );
        final uploadId = (begin['uploadId'] as String? ?? '').trim();
        final offset = (begin['offset'] as num?)?.toInt() ?? 0;
        if (uploadId.isEmpty || offset < 0 || offset > size) {
          throw AppError(
            AppErrorCategory.integrity,
            code: lanErrUploadOffset,
            message: lanDefaultErrorMessage(lanErrUploadOffset),
          );
        }
        onSourceRestart?.call();
        String fullMd5;
        if (offset < size) {
          // 续传时先完整读一遍源文件算整文件 MD5（用于 complete 校验）；
          // 新上传则边传边算，不额外多读一遍。
          final precomputed = offset > 0 ? await _md5File(localPath) : null;
          final digest = MD5Digest()..reset();
          final uri = Uri(
            scheme: 'https',
            host: session.host,
            port: session.port,
            path: '$lanApiPrefix/fs/upload',
            queryParameters: {'uploadId': uploadId, 'offset': '$offset'},
          );
          final request = await pinned.client
              .openUrl('PUT', uri)
              .timeout(const Duration(seconds: 15));
          request.headers.set(
            HttpHeaders.authorizationHeader,
            'Bearer ${session.token}',
          );
          request.headers.contentType = ContentType.binary;
          request.contentLength = size - offset;
          var sent = offset;
          final source = File(localPath)
              .openRead(offset)
              .transform(
                StreamTransformer<List<int>, List<int>>.fromHandlers(
                  handleData: (chunk, sink) {
                    final bytes = chunk is Uint8List
                        ? chunk
                        : Uint8List.fromList(chunk);
                    if (offset == 0) digest.update(bytes, 0, bytes.length);
                    onSourceChunk?.call(bytes);
                    sent += bytes.length;
                    onProgress?.call(sent);
                    sink.add(bytes);
                  },
                ),
              );
          await request.addStream(source);
          final response = await request.close();
          final text = await utf8.decoder.bind(response).join();
          final decoded = _tryDecodeMap(text);
          if (response.statusCode < 200 || response.statusCode >= 300) {
            throw lanErrorFromResponse(response.statusCode, decoded);
          }
          fullMd5 = offset == 0 ? _finishMd5(digest) : precomputed!;
        } else {
          // 服务端已收到完整字节（续传的最后一步）：只需补做 complete。
          fullMd5 = await _md5File(localPath);
          onProgress?.call(size);
        }
        final complete = await _jsonCall(
          pinned,
          session.host,
          session.port,
          'POST',
          '/fs/upload/complete',
          token: session.token,
          body: {'uploadId': uploadId, 'md5': fullMd5},
          timeout: const Duration(seconds: 30),
        );
        final returnedMd5 = (complete['md5'] as String? ?? '').toLowerCase();
        final returnedSize = (complete['size'] as num?)?.toInt();
        if (!constantTimeEquals(returnedMd5, fullMd5) || returnedSize != size) {
          throw AppError(
            AppErrorCategory.integrity,
            code: lanErrVerifyMismatch,
            message: lanDefaultErrorMessage(lanErrVerifyMismatch),
          );
        }
        return;
      } on FileSystemException catch (error) {
        throw AppError(
          AppErrorCategory.disk,
          code: 'lan.localIo',
          message: error.message,
        );
      } on Object catch (error) {
        final mapped = _mapIoError(error, pinned);
        final tokenInvalid = mapped.code == lanErrTokenInvalid;
        final transient =
            mapped.category == AppErrorCategory.network ||
            mapped.category == AppErrorCategory.tls ||
            tokenInvalid;
        if (transient) _sessions.remove(_sessionKey(cfg));
        // 只在会话令牌失效时内部重配对一次；网络类错误交给上层重试策略，
        // 这样用户暂停/取消时不会被这里多等一轮重新发现。
        if (tokenInvalid && attempt == 0) continue;
        throw mapped;
      } finally {
        if (pinned != null) _closePinned(pinned);
      }
    }
  }

  /// 把上传批次状态同步给接收端（暂停 / 取消 / 继续）。
  ///
  /// 尽力而为：接收端不在线或通道不支持时只记日志，不能影响发送端本地的
  /// 暂停、取消流程。连接不登记在 [_activeClients] 里，避免紧随其后的
  /// `abortAll()` 把这条状态通知一起掐掉。
  Future<void> setUploadBatchState(
    RemoteConfig cfg,
    String batchId,
    RemoteUploadBatchState state,
  ) async {
    final id = batchId.trim();
    if (id.isEmpty) return;
    try {
      final session = await _ensureSession(cfg);
      final pinned = _newPinned(
        cfg.lan!.fingerprint,
        connectionTimeout: const Duration(seconds: 5),
      );
      try {
        await _jsonCall(
          pinned,
          session.host,
          session.port,
          'POST',
          '/fs/upload/state',
          token: session.token,
          body: {'taskId': _clip(id, 128), 'state': state.name},
          timeout: const Duration(seconds: 5),
        );
      } finally {
        _closePinned(pinned);
      }
    } on Object catch (error) {
      AppLogger.instance.debug('lan', 'upload.stateSyncFailed', {
        'taskId': id,
        'state': state.name,
        'error': '$error',
      });
    }
  }

  // -------------------------------------------------------------------------
  // 下载：单流 + Range 续传 + 落盘复验后原子改名
  // -------------------------------------------------------------------------

  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    final done = _download(cfg, remotePath, localPath, onProgress: onProgress);
    _trackProject(done);
    return TransferHandle(
      remotePath: remotePath,
      localPath: localPath,
      done: done,
    );
  }

  Future<void> _download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    final partial = File('$localPath.partial');
    try {
      await partial.parent.create(recursive: true);
    } on FileSystemException catch (error) {
      throw AppError(
        AppErrorCategory.disk,
        code: 'lan.localIo',
        message: error.message,
      );
    }
    for (var attempt = 0; attempt < 2; attempt++) {
      _PinnedClient? pinned;
      try {
        final session = await _ensureSession(cfg, forcePair: attempt > 0);
        pinned = _createPinned(
          cfg.lan!.fingerprint,
          connectionTimeout: const Duration(seconds: 10),
        );
        var existing = 0;
        if (await partial.exists()) existing = await partial.length();
        final digest = MD5Digest()..reset();
        if (existing > 0) await _updateDigestFromFile(digest, partial);
        final uri = Uri(
          scheme: 'https',
          host: session.host,
          port: session.port,
          path: '$lanApiPrefix/fs/file',
          queryParameters: {'path': remotePath},
        );
        final request = await pinned.client
            .getUrl(uri)
            .timeout(const Duration(seconds: 15));
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer ${session.token}',
        );
        if (existing > 0) {
          request.headers.set(HttpHeaders.rangeHeader, 'bytes=$existing-');
        }
        final response = await request.close().timeout(
          const Duration(seconds: 15),
        );
        if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
          await response.drain<void>();
          if (await partial.exists()) await partial.delete();
          if (attempt == 0) continue;
          throw AppError(
            AppErrorCategory.integrity,
            code: lanErrRequestFailed,
            message: lanDefaultErrorMessage(lanErrRequestFailed),
          );
        }
        if (response.statusCode != 200 && response.statusCode != 206) {
          final text = await utf8.decoder.bind(response).join();
          throw lanErrorFromResponse(response.statusCode, _tryDecodeMap(text));
        }
        var startOffset = existing;
        if (response.statusCode == 200 && existing > 0) {
          // 服务端忽略 Range / 从头返回：截断重写，不能追加。
          startOffset = 0;
          digest.reset();
          if (await partial.exists()) await partial.delete();
        }
        var total = int.tryParse(
          response.headers.value('x-qbackup-size') ?? '',
        );
        if (total == null || total < 0) {
          final contentLength = response.contentLength;
          if (contentLength >= 0) total = startOffset + contentLength;
        }
        RandomAccessFile? handle;
        try {
          handle = await partial.open(
            mode: startOffset == 0 ? FileMode.write : FileMode.append,
          );
          var written = startOffset;
          await for (final chunk in response) {
            final bytes = chunk is Uint8List
                ? chunk
                : Uint8List.fromList(chunk);
            if (bytes.isEmpty) continue;
            await handle.writeFrom(bytes);
            digest.update(bytes, 0, bytes.length);
            written += bytes.length;
            onProgress?.call(written);
            if (total != null && total >= 0 && written > total) {
              throw AppError(
                AppErrorCategory.integrity,
                code: lanErrVerifyMismatch,
                message: lanDefaultErrorMessage(lanErrVerifyMismatch),
              );
            }
          }
          await handle.flush();
          await handle.close();
          handle = null;
          if (total != null && total >= 0 && written != total) {
            throw AppError(
              AppErrorCategory.network,
              code: lanErrNetworkFailed,
              message: '接收端返回的文件长度不足（$written/$total）',
            );
          }
        } on Object {
          try {
            await handle?.close();
          } on Object {
            // 忽略。
          }
          rethrow;
        }
        final streamDigest = _finishMd5(digest);
        // 落盘复验：重新读回 .partial 算 MD5，与流式摘要一致才发布正式文件。
        final diskDigest = await _md5File(partial.path);
        if (!constantTimeEquals(streamDigest, diskDigest)) {
          try {
            await partial.delete();
          } on Object {
            // 忽略。
          }
          throw AppError(
            AppErrorCategory.integrity,
            code: lanErrVerifyMismatch,
            message: lanDefaultErrorMessage(lanErrVerifyMismatch),
          );
        }
        final target = File(localPath);
        if (await target.exists()) await target.delete();
        await partial.rename(localPath);
        return;
      } on FileSystemException catch (error) {
        throw AppError(
          AppErrorCategory.disk,
          code: 'lan.localIo',
          message: error.message,
        );
      } on Object catch (error) {
        final mapped = _mapIoError(error, pinned);
        final tokenInvalid = mapped.code == lanErrTokenInvalid;
        final transient =
            mapped.category == AppErrorCategory.network ||
            mapped.category == AppErrorCategory.tls ||
            tokenInvalid;
        if (transient) _sessions.remove(_sessionKey(cfg));
        if (tokenInvalid && attempt == 0) continue;
        throw mapped;
      } finally {
        if (pinned != null) _closePinned(pinned);
      }
    }
  }

  // -------------------------------------------------------------------------
  // 会话与请求基础
  // -------------------------------------------------------------------------

  Future<T> _withSession<T>(
    RemoteConfig cfg,
    Future<T> Function(_PinnedClient pinned, _ClientSession session) action,
  ) async {
    var session = await _ensureSession(cfg);
    for (var attempt = 0; attempt < 2; attempt++) {
      final pinned = _createPinned(
        cfg.lan!.fingerprint,
        connectionTimeout: const Duration(seconds: 5),
      );
      try {
        return await action(pinned, session);
      } on AppError catch (error) {
        final tokenInvalid = error.code == lanErrTokenInvalid;
        if (error.category == AppErrorCategory.network ||
            error.category == AppErrorCategory.tls ||
            tokenInvalid) {
          _sessions.remove(_sessionKey(cfg));
        }
        // 令牌失效自动重配对一次；网络类错误直接上抛，由上层重试策略
        // 在检查取消之后重新进入（重新解析端点、重新配对）。
        if (tokenInvalid && attempt == 0) {
          session = await _ensureSession(cfg, forcePair: true);
          continue;
        }
        rethrow;
      } finally {
        _closePinned(pinned);
      }
    }
    throw AppError(
      AppErrorCategory.auth,
      code: lanErrPairingInvalid,
      message: lanDefaultErrorMessage(lanErrPairingInvalid),
    );
  }

  Future<Map<String, dynamic>> _jsonCall(
    _PinnedClient pinned,
    String host,
    int port,
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
    String? token,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final uri = Uri(
      scheme: 'https',
      host: host,
      port: port,
      path: '$lanApiPrefix$path',
      queryParameters: query == null || query.isEmpty ? null : query,
    );
    try {
      final request = await pinned.client.openUrl(method, uri).timeout(timeout);
      if (token != null) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        request.headers.contentType = ContentType.json;
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join().timeout(timeout);
      final decoded = _tryDecodeMap(text);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw lanErrorFromResponse(response.statusCode, decoded);
      }
      return decoded ?? <String, dynamic>{};
    } on AppError {
      rethrow;
    } on FileSystemException {
      rethrow;
    } on Object catch (error) {
      throw _mapIoError(error, pinned);
    }
  }

  Map<String, dynamic>? _tryDecodeMap(String text) {
    if (text.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) return decoded.cast<String, dynamic>();
    } on Object {
      // 非 JSON 响应体：由调用方按状态码映射。
    }
    return null;
  }

  _PinnedClient _newPinned(
    String expectedFingerprint, {
    required Duration connectionTimeout,
  }) {
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..findProxy = ((_) => 'DIRECT')
      ..connectionTimeout = connectionTimeout
      ..idleTimeout = const Duration(seconds: 30)
      ..userAgent = 'Sync-LAN/1';
    final pinned = _PinnedClient(client, expectedFingerprint);
    client.badCertificateCallback = (certificate, host, port) {
      try {
        final actual = LanIdentity.fingerprintFromCertificateDer(
          certificate.der,
        );
        if (constantTimeEquals(actual, expectedFingerprint)) return true;
      } on Object {
        // 证书解析失败按不通过处理。
      }
      pinned.mismatch = true;
      return false;
    };
    return pinned;
  }

  _PinnedClient _createPinned(
    String expectedFingerprint, {
    required Duration connectionTimeout,
  }) {
    final pinned = _newPinned(
      expectedFingerprint,
      connectionTimeout: connectionTimeout,
    );
    _activeClients.add(pinned);
    return pinned;
  }

  void _closePinned(_PinnedClient pinned) {
    _activeClients.remove(pinned);
    try {
      pinned.close();
    } on Object {
      // 已关闭。
    }
  }

  String _sessionKey(RemoteConfig cfg) =>
      '${cfg.id}|${cfg.lan?.pairingCodeSealed ?? ''}';

  AppError _mapIoError(Object error, _PinnedClient? pinned) {
    if (error is AppError) return error;
    if (error is HandshakeException) {
      final mismatch = pinned?.mismatch ?? false;
      return AppError(
        AppErrorCategory.tls,
        code: mismatch ? lanErrTlsFingerprintMismatch : lanErrTlsFailed,
        message: mismatch
            ? lanDefaultErrorMessage(lanErrTlsFingerprintMismatch)
            : '与接收端的 TLS 握手失败',
      );
    }
    if (error is TlsException) {
      final mismatch = pinned?.mismatch ?? false;
      return AppError(
        AppErrorCategory.tls,
        code: mismatch ? lanErrTlsFingerprintMismatch : lanErrTlsFailed,
        message: mismatch
            ? lanDefaultErrorMessage(lanErrTlsFingerprintMismatch)
            : '与接收端的安全连接失败',
      );
    }
    if (error is SocketException || error is TimeoutException) {
      return AppError(
        AppErrorCategory.network,
        code: lanErrNetworkFailed,
        message: lanDefaultErrorMessage(lanErrNetworkFailed),
      );
    }
    if (error is HttpException) {
      return AppError(
        AppErrorCategory.network,
        code: lanErrNetworkFailed,
        message: lanDefaultErrorMessage(lanErrNetworkFailed),
      );
    }
    if (error is FileSystemException) {
      return AppError(
        AppErrorCategory.disk,
        code: 'lan.localIo',
        message: error.message,
      );
    }
    return AppError(
      AppErrorCategory.network,
      code: lanErrRequestFailed,
      message: '$error',
    );
  }

  Future<T> _mapErrors<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on AppError {
      rethrow;
    } on Object catch (error) {
      AppLogger.instance.debug('lan', 'client.mappedError', {
        'type': error.runtimeType.toString(),
      });
      throw _mapIoError(error, null);
    }
  }

  void _trackProject(Future<void> future) {
    _activeTransfers++;
    future.whenComplete(() => _activeTransfers--).ignore();
  }

  static String _clip(String value, int max) =>
      value.length <= max ? value : value.substring(0, max);

  static String _finishMd5(MD5Digest digest) {
    final out = Uint8List(16);
    final length = digest.doFinal(out, 0);
    return _hex(out.sublist(0, length));
  }

  static String _hex(List<int> bytes) {
    final buffer = StringBuffer();
    for (final byte in bytes) {
      buffer.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  static Future<String> _md5File(String path) async {
    final digest = MD5Digest()..reset();
    await for (final chunk in File(path).openRead()) {
      final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
      digest.update(bytes, 0, bytes.length);
    }
    return _finishMd5(digest);
  }

  static Future<void> _updateDigestFromFile(MD5Digest digest, File file) async {
    await for (final chunk in file.openRead()) {
      final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
      digest.update(bytes, 0, bytes.length);
    }
  }
}

class _ClientSession {
  _ClientSession({
    required this.host,
    required this.port,
    required this.token,
    required this.expiresAt,
  });

  final String host;
  final int port;
  final String token;
  final DateTime expiresAt;
}

class _PinnedClient {
  _PinnedClient(this.client, this.expectedFingerprint);

  final HttpClient client;
  final String expectedFingerprint;
  bool mismatch = false;

  void close() => client.close(force: true);
}
