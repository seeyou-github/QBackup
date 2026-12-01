import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/features/remote/application/remote_browser.dart';

void main() {
  const location = (remoteId: 'r1', path: '');

  test('returns a cached listing before the TTL expires', () {
    var now = DateTime(2026, 12, 1, 12);
    final cache = RemoteListingCache(clock: () => now);
    final entries = [const RemoteEntry(path: 'a', isDirectory: false)];

    cache.put(location, entries);
    now = now.add(const Duration(seconds: 59));

    expect(cache.getFresh(location), same(entries));
  });

  test('expires a cached listing after the TTL', () {
    var now = DateTime(2026, 12, 1, 12);
    final cache = RemoteListingCache(clock: () => now);

    cache.put(location, [const RemoteEntry(path: 'a', isDirectory: false)]);
    now = now.add(const Duration(seconds: 61));

    expect(cache.getFresh(location), isNull);
  });

  test('keys entries by remote and path', () {
    final cache = RemoteListingCache();
    final root = [const RemoteEntry(path: 'a', isDirectory: false)];
    final sub = [const RemoteEntry(path: 'b', isDirectory: true)];

    cache.put((remoteId: 'r1', path: ''), root);
    cache.put((remoteId: 'r1', path: 'sub'), sub);
    cache.put((remoteId: 'r2', path: ''), const []);

    expect(cache.getFresh((remoteId: 'r1', path: '')), same(root));
    expect(cache.getFresh((remoteId: 'r1', path: 'sub')), same(sub));
    expect(cache.getFresh((remoteId: 'r2', path: '')), isEmpty);
  });

  test('invalidate and clear drop cached entries', () {
    final cache = RemoteListingCache();
    cache.put(location, [const RemoteEntry(path: 'a', isDirectory: false)]);

    cache.invalidate(location);
    expect(cache.getFresh(location), isNull);

    cache.put(location, [const RemoteEntry(path: 'a', isDirectory: false)]);
    cache.clear();
    expect(cache.getFresh(location), isNull);
  });
}
