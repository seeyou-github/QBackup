import 'dart:io';

import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_capabilities.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/services/remote_service.dart';

typedef ListCall = ({String remoteId, String path});

class FakeRemoteService implements RemoteService {
  final Map<String, Map<String, List<RemoteEntry>>> trees = {};
  final List<ListCall> listCalls = [];
  final List<ListCall> mkdirCalls = [];
  final List<String> downloadCalls = [];
  AppError? listError;
  AppError? mkdirError;

  /// 远端已存在的文件内容（完整路径 → 字节）。
  ///
  /// 默认是空的：这个 fake 早先只关心「列目录」，download 不会落文件。同步
  /// 快照需要真实内容，用例用 `seedFile` 显式摆一份；没摆的路径仍然走
  /// 「下回来却没有文件」的旧行为。
  final Map<String, List<int>> storedFiles = {};

  void seed(String remoteId, String path, List<RemoteEntry> entries) =>
      (trees[remoteId] ??= {})[path] = List.of(entries);

  void seedFile(String remotePath, List<int> bytes) =>
      storedFiles[remotePath] = bytes;

  @override
  Future<RemoteCapabilities> capabilities(RemoteConfig cfg) async =>
      RemoteCapabilities.unknown;

  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) async {
    listCalls.add((remoteId: cfg.id, path: path));
    final error = listError;
    if (error != null) throw error;
    return List.of(trees[cfg.id]?[path] ?? const []);
  }

  @override
  Future<void> mkdir(RemoteConfig cfg, String path) async {
    mkdirCalls.add((remoteId: cfg.id, path: path));
    final error = mkdirError;
    if (error != null) throw error;
    final segments = path.split('/');
    segments.removeLast();
    final parent = segments.join('/');
    final parentEntries = (trees[cfg.id] ??= {}).putIfAbsent(
      parent,
      () => <RemoteEntry>[],
    );
    parentEntries.add(RemoteEntry(path: path, isDirectory: true));
  }

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
  }) async => TransferHandle(
    remotePath: remotePath,
    localPath: localPath,
    done: Future.value(),
  );

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    downloadCalls.add(remotePath);
    final bytes = storedFiles[remotePath];
    if (bytes != null) {
      final target = File(localPath);
      await target.parent.create(recursive: true);
      await target.writeAsBytes(bytes, flush: true);
    }
    return TransferHandle(
      remotePath: remotePath,
      localPath: localPath,
      done: Future.value(),
    );
  }
}
