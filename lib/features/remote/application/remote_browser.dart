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
  const RemoteBrowserState({this.remoteId, this.path = ''});

  final String? remoteId;
  final String path;
}

class RemoteBrowserController extends Notifier<RemoteBrowserState> {
  @override
  RemoteBrowserState build() => const RemoteBrowserState();

  void selectRemote(String remoteId) =>
      state = RemoteBrowserState(remoteId: remoteId);

  void enter(String path) =>
      state = RemoteBrowserState(remoteId: state.remoteId, path: path);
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
