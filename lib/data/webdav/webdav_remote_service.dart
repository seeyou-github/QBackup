import 'dart:io';
import 'dart:math';

import '../../core/app_info.dart';
import '../../core/errors/app_error.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/models/remote.dart';
import '../../domain/models/remote_capabilities.dart';
import '../../domain/models/remote_config.dart';
import '../../domain/models/remote_entry.dart';
import '../../domain/models/transfer_settings.dart';
import '../../domain/services/remote_service.dart';
import '../secure/credential_store.dart';
import 'chunk_uploader.dart';
import 'range_download.dart';
import 'webdav_client.dart';
import 'webdav_path.dart';

class WebDavRemoteService
    implements
        RemoteService,
        RemoteFileRemover,
        RemoteFileMover,
        RemoteFileCopier,
        RemoteRangeReader,
        RemoteTransferAbort {
  WebDavRemoteService(
    this._credentials, {
    this.allowInsecureHttp = false,
    this.httpClientFactory,
    this.chunkThresholdBytes = defaultChunkThresholdBytes,
    this.chunkSizeBytes = RemoteCapabilities.defaultChunkSizeBytes,
    this.transferIdFactory,
    TransferSettings Function()? transferSettings,
  }) : _transferSettings = transferSettings ?? (() => const TransferSettings());

  final CredentialStore _credentials;
  final bool allowInsecureHttp;
  final HttpClient Function()? httpClientFactory;

  /// 分块上传阈值（设计文档 §8.2）；小阈值便于测试与受限服务器。
  final int chunkThresholdBytes;

  /// 单个分块大小（默认 10MiB）。
  final int chunkSizeBytes;

  /// 全局传输参数（并发/段长）。每次传输时现读，改设置不用重建服务。
  ///
  /// 不放进构造函数里存成 int：那样用户改完设置得重启应用才生效，而且服务
  /// 一旦被重建就会 `close()` 掉在途连接，把正在跑的备份掐断。
  final TransferSettings Function() _transferSettings;

  TransferSettings get _settings => _transferSettings();

  /// 分块上传的并发连接数：单文件也能吃满多条连接的带宽。
  int get chunkConcurrency => _settings.uploadConcurrency;

  /// 单文件内同时下载的分段数。
  ///
  /// 段长为「不分段」（0）时恒为 1：设置里这一项被灰掉，运行时也不能偷偷生效。
  int get downloadConcurrency =>
      segmentSizeBytes > 0 ? _settings.segmentConcurrency : 1;

  /// 分段下载的段长；0 表示不分段（整个文件走单流）。
  int get segmentSizeBytes => _settings.segmentSizeBytes;

  /// 分块会话标识生成器；测试可注入固定值以验证断点续传。
  final String Function()? transferIdFactory;
  final Map<String, WebDavClient> _clients = {};
  final Map<String, String> _signatures = {};

  @override
  Future<RemoteCapabilities> capabilities(RemoteConfig cfg) async =>
      (await _clientFor(cfg)).probeCapabilities();

  /// 临时探测：直接使用给定配置构建一次性客户端，不缓存、不落盘。
  Future<RemoteCapabilities> probeDirect(WebDavConfig config) async {
    // 「测试连接」也要走系统代理，否则取消勾选的用户测出来永远是失败。
    final client = WebDavClient(config, httpClient: httpClientFactory?.call());
    try {
      return await client.probeCapabilities();
    } finally {
      client.close();
    }
  }

  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) async =>
      (await _clientFor(cfg)).list(path);

  @override
  Future<void> mkdir(RemoteConfig cfg, String path) async =>
      (await _clientFor(cfg)).mkdir(path);

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    final done = _upload(cfg, localPath, remotePath, onProgress: onProgress);
    return TransferHandle(
      remotePath: remotePath,
      localPath: localPath,
      done: done,
    );
  }

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    final done = _download(cfg, remotePath, localPath, onProgress: onProgress);
    return TransferHandle(
      remotePath: remotePath,
      localPath: localPath,
      done: done,
    );
  }

  /// 同步模式删除远端多余文件（404 视为成功）。
  @override
  Future<void> delete(RemoteConfig cfg, String path) async =>
      (await _clientFor(cfg)).delete(path);

  /// 清单写入的原子替换（PUT `.tmp` → MOVE 正式文件）。
  @override
  Future<void> move(RemoteConfig cfg, String from, String to) async =>
      (await _clientFor(cfg)).move(from, to);

  /// 远端页的「复制 / 粘贴」：服务端直接复制，不落本地。
  @override
  Future<void> copy(RemoteConfig cfg, String from, String to) async =>
      (await _clientFor(cfg)).copy(from, to);

  /// 抽样回读（设计文档 §6.6）：用于上传后的前缀哈希校验。
  @override
  Future<List<int>> readRange(
    RemoteConfig cfg,
    String path,
    int offset,
    int length,
  ) async => (await _clientFor(cfg)).readRange(path, offset, length);

  Future<void> _upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    final client = await _clientFor(cfg);
    final file = File(localPath);
    final int length;
    try {
      length = await file.length();
    } on FileSystemException catch (error) {
      throw AppError(
        AppErrorCategory.disk,
        code: 'io.local',
        message: error.toString(),
      );
    }

    // 大文件且服务端声明支持分块（`DAV: extended-mkcol`）才走分块，失败回退
    // 整文件 PUT。判断依据是服务端声明的能力，不看它是哪个品牌的实现。
    if (length >= chunkThresholdBytes) {
      final capabilities = await client.probeCapabilities();
      if (capabilities.chunkUpload) {
        AppLogger.instance.debug('webdav', 'chunk.upload', {
          'path': remotePath,
          'size': length,
          'chunk': chunkSizeBytes,
        });
        try {
          await client.ensureDirectory(WebDavPath.dirname(remotePath));
          await WebDavChunkUploader(
            sink: client,
            chunkSizeBytes: chunkSizeBytes,
            concurrency: chunkConcurrency,
          ).upload(
            remotePath: remotePath,
            file: file,
            totalBytes: length,
            transferId: transferIdFactory?.call() ?? _transferId(),
            onProgress: onProgress,
          );
          return;
        } on AppError catch (error) {
          if (error.category == AppErrorCategory.auth ||
              error.category == AppErrorCategory.cancelled) {
            rethrow;
          }
          // 分块失败（目录冲突/组装失败/服务端没真的支持）回退整文件流式 PUT。
          AppLogger.instance.warn('webdav', 'chunk.fallback', {
            'path': remotePath,
            'code': error.code ?? '',
          });
        }
      } else {
        // 达到阈值却没走分块：服务端没声明 extended-mkcol。留一条日志，
        // 否则「上传了但没分块」在外部完全看不出来。
        AppLogger.instance.debug('webdav', 'chunk.unsupported', {
          'path': remotePath,
          'size': length,
          'server': capabilities.server,
        });
      }
    }
    await client.upload(
      remotePath,
      file.openRead(),
      length: length,
      onProgress: onProgress,
    );
  }

  /// 分块上传的会话标识：仅用于服务端分块目录命名，不含任何敏感信息。
  String _transferId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
      '${Random().nextInt(0x7fffffff).toRadixString(36)}';

  /// 下载：**不分品牌、不设大小门槛**，一律交给 [RangeDownloader]。
  ///
  /// 它内部按段长切段并发拉取，文件不足一段时自动退化成单流，服务端不认
  /// Range 时退化成全量重写——所以「分段」不是一条特殊路线，而是默认路线。
  Future<void> _download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    final client = await _clientFor(cfg);
    final size = await client.sizeOf(remotePath);
    final RangeDownloadResult result;
    try {
      result =
          await RangeDownloader(
            concurrency: downloadConcurrency,
            segmentSizeBytes: segmentSizeBytes,
          ).download(
            source: client,
            remotePath: remotePath,
            localPath: localPath,
            expectedSize: size,
            onProgress: onProgress,
          );
    } on AppError {
      rethrow;
    } on Object catch (error, stack) {
      // 响应流是在 `read()` 返回**之后**才消费的，所以断流不会经过客户端
      // 的异常映射，会以裸 HttpException 逃出去：既绕过重试策略，又被上层
      // 记成 internal。这里补上映射，已下完的段由 RangeDownloader 保留。
      AppLogger.instance.exception(
        'webdav',
        'download.streamFailed',
        error,
        stack,
        {'path': remotePath, 'expected': size ?? -1},
      );
      throw AppError(
        AppErrorCategory.network,
        code: 'webdav.download',
        message: error.toString(),
      );
    }
    // 续传与全量重下的**最终字节完全一样**，只有这里能看出到底续没续上。
    // resumedFrom=0 说明这次是全新开始（或服务端没接受 Range）。
    AppLogger.instance.info('webdav', 'download.done', {
      'path': remotePath,
      'resumedFrom': result.resumedFrom,
      'bytes': result.bytes,
      'total': result.totalBytes ?? -1,
      'segment': segmentSizeBytes,
      'concurrency': downloadConcurrency,
    });
  }

  Future<WebDavClient> _clientFor(RemoteConfig cfg) async {
    final webdav = cfg.webdav;
    if (cfg.kind != RemoteKind.webdav || webdav == null) {
      throw AppError(
        AppErrorCategory.config,
        code: 'remote.notWebdav',
        message: 'Remote ${cfg.id} is not WebDAV',
      );
    }
    // 口令优先用配置里随包走的那份密文；配置里只有 ref 时读 credentials.json。
    final inline = webdav.password;
    final password = inline.isNotEmpty
        ? inline
        : (webdav.passwordRef.isEmpty
              ? ''
              : (await _credentials.read(webdav.passwordRef)) ?? '');
    final signature = [
      webdav.url,
      webdav.username,
      password,
      '${webdav.allowInsecureHttp || allowInsecureHttp}',
    ].join('\u0000');
    final existing = _clients[cfg.id];
    if (existing != null && _signatures[cfg.id] == signature) {
      return existing;
    }
    existing?.close();
    final client = WebDavClient(
      WebDavConfig(
        baseUrl: webdav.url,
        username: webdav.username,
        password: password,
        allowInsecureHttp: webdav.allowInsecureHttp || allowInsecureHttp,
        userAgent: 'QBackup/${AppInfo.version}',
      ),
      httpClient: httpClientFactory?.call(),
    );
    _clients[cfg.id] = client;
    _signatures[cfg.id] = signature;
    return client;
  }

  void close() {
    for (final client in _clients.values) {
      client.close();
    }
    _clients.clear();
    _signatures.clear();
  }

  /// 立刻断掉所有在途连接（取消运行用）。
  ///
  /// 只置取消位是不够的：`TransferEngine` 只在两个文件之间检查令牌，一个
  /// 正在流的大文件会一直跑到结束——用户看到「已取消」，磁盘却还在涨。
  /// 断开连接后传输以网络错误结束，`TransferEngine` 的重试入口看到令牌已
  /// 取消会直接放弃，`.partial` 原样保留给下次续传。
  @override
  void abortTransfers() {
    if (_clients.isEmpty) return;
    AppLogger.instance.info('webdav', 'abort.transfers', {
      'clients': _clients.length,
    });
    close();
  }
}
