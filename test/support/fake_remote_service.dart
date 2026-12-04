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
  AppError? listError;
  AppError? mkdirError;

  void seed(String remoteId, String path, List<RemoteEntry> entries) =>
      (trees[remoteId] ??= {})[path] = List.of(entries);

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
  }) async => TransferHandle(
    remotePath: remotePath,
    localPath: localPath,
    done: Future.value(),
  );
}
