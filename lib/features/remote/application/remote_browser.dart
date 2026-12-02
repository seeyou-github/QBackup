import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/errors/app_error.dart';
import '../../../core/errors/auto_retry.dart';
import '../../../domain/models/remote.dart';
import '../../../domain/models/remote_config.dart';
import '../../../domain/models/remote_entry.dart';

typedef RemoteLocation = ({String remoteId, String path});

class _CacheEntry {
  const _CacheEntry(this.entries, this.loadedAt);

  final List<RemoteEntry> entries;
  final DateTime loadedAt;
}

/// 目录列表缓存；默认 TTL 60 秒（设计文档 M2-T7）。
class RemoteListingCache {
  RemoteListingCache({
    this.ttl = const Duration(seconds: 60),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration ttl;
  final DateTime Function() _clock;
  final Map<RemoteLocation, _CacheEntry> _entries = {};

  List<RemoteEntry>? getFresh(RemoteLocation location) {
    final entry = _entries[location];
    if (entry == null) return null;
    if (_clock().difference(entry.loadedAt) >= ttl) {
      _entries.remove(location);
      return null;
    }
    return entry.entries;
  }

  void put(RemoteLocation location, List<RemoteEntry> entries) =>
      _entries[location] = _CacheEntry(entries, _clock());

  void invalidate(RemoteLocation location) => _entries.remove(location);

  void clear() => _entries.clear();
}

class RemoteBrowserState {
  const RemoteBrowserState({
    this.remoteId,
    this.path = '',
    this.selecting = false,
    this.selection = const <String>{},
    this.clipboard,
  });

  final String? remoteId;
  final String path;

  /// 是否处于多选模式；退出时清空选中集。
  final bool selecting;

  /// 选中的条目路径（相对设备根）。
  final Set<String> selection;

  /// 复制/剪切剪贴板；与 [path] 无关，切目录后仍可粘贴。
  final RemoteClipboard? clipboard;

  RemoteBrowserState copyWith({
    String? remoteId,
    String? path,
    bool? selecting,
    Set<String>? selection,
    RemoteClipboard? clipboard,
    bool clearClipboard = false,
  }) => RemoteBrowserState(
    remoteId: remoteId ?? this.remoteId,
    path: path ?? this.path,
    selecting: selecting ?? this.selecting,
    selection: selection ?? this.selection,
    clipboard: clearClipboard ? null : (clipboard ?? this.clipboard),
  );
}

/// 一次「复制 / 剪切」操作的内容：源目录 + 条目，粘贴时按 cut 决定走
/// `MOVE` 还是 `COPY`。
class RemoteClipboard {
  const RemoteClipboard({
    required this.remoteId,
    required this.sourceDir,
    required this.paths,
    required this.cut,
  });

  final String remoteId;
  final String sourceDir;
  final List<String> paths;
  final bool cut;
}

class RemoteBrowserController extends Notifier<RemoteBrowserState> {
  @override
  RemoteBrowserState build() => const RemoteBrowserState();

  void selectRemote(String remoteId) =>
      state = RemoteBrowserState(remoteId: remoteId);

  /// 切目录时保留剪贴板，但退出多选。
  void enter(String path) => state = state.copyWith(
    path: path,
    selecting: false,
    selection: const <String>{},
  );

  void setSelecting(bool value) => state = state.copyWith(
    selecting: value,
    selection: value ? state.selection : const <String>{},
  );

  void toggle(String path) {
    final next = {...state.selection};
    if (!next.remove(path)) next.add(path);
    state = state.copyWith(selection: next);
  }

  void selectAll(Iterable<String> paths) =>
      state = state.copyWith(selection: paths.toSet());

  void invertSelection(Iterable<String> paths) {
    final all = paths.toSet();
    state = state.copyWith(
      selection: {
        for (final path in all)
          if (!state.selection.contains(path)) path,
      },
    );
  }

  void clearSelection() => state = state.copyWith(selection: const <String>{});

  /// [remoteId] 由调用方给出：state.remoteId 可能还是 null（用户没动过下拉），
  /// 而实际浏览的是第一个设备，粘贴时必须按真实设备判断。
  void copy(
    List<String> paths, {
    required bool cut,
    required String remoteId,
  }) => state = state.copyWith(
    clipboard: RemoteClipboard(
      remoteId: remoteId,
      sourceDir: state.path,
      paths: paths,
      cut: cut,
    ),
    selecting: false,
    selection: const <String>{},
  );

  void clearClipboard() => state = state.copyWith(clearClipboard: true);
}

final remoteListingCacheProvider = Provider<RemoteListingCache>(
  (ref) => RemoteListingCache(),
);

final remoteBrowserProvider =
    NotifierProvider<RemoteBrowserController, RemoteBrowserState>(
      RemoteBrowserController.new,
    );

final remoteListingProvider =
    FutureProvider.family<List<RemoteEntry>, RemoteLocation>((
      ref,
      location,
    ) async {
      final cache = ref.watch(remoteListingCacheProvider);
      final cached = cache.getFresh(location);
      if (cached != null) return cached;

      final remotes = await ref.watch(remotesProvider.future);
      RemoteConfig? remote;
      for (final candidate in remotes) {
        if (candidate.id == location.remoteId &&
            candidate.kind == RemoteKind.webdav) {
          remote = candidate;
          break;
        }
      }
      if (remote == null) {
        throw AppError(
          AppErrorCategory.config,
          code: 'remote.notFound',
          message: 'Remote ${location.remoteId} not found',
        );
      }

      final entries = await ref
          .watch(remoteServiceProvider)
          .list(remote, location.path);
      cache.put(location, entries);
      return entries;
    }, retry: noAutoRetry);
