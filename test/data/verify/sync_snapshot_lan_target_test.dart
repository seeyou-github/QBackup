import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/verify/sync_snapshot.dart';

void main() {
  group('快照目标身份（局域网）', () {
    test('局域网目标必须指纹一致才算同一目标', () {
      const a = SyncSnapshotTarget(
        kind: 'lan',
        name: '客厅电脑',
        path: 'Backup/Photos',
        id: 'fp-a',
      );
      const b = SyncSnapshotTarget(
        kind: 'lan',
        name: '客厅电脑',
        path: 'Backup/Photos',
        id: 'fp-b',
      );
      expect(a.matches(a), isTrue);
      expect(a.matches(b), isFalse);
      expect(
        a.matches(SyncSnapshotTarget(kind: 'lan', name: a.name, path: a.path)),
        isFalse,
      );
    });

    test('WebDAV / 本地目标不要求 id，保持原有语义', () {
      const webdav = SyncSnapshotTarget(
        kind: 'webdav',
        name: 'NAS',
        path: 'photos',
      );
      const same = SyncSnapshotTarget(
        kind: 'webdav',
        name: 'NAS',
        path: 'photos',
        id: 'ignored',
      );
      expect(webdav.matches(same), isTrue);

      const localA = SyncSnapshotTarget(
        kind: 'local',
        name: '本地',
        path: 'D:/Backup',
      );
      const localB = SyncSnapshotTarget(
        kind: 'local',
        name: '本地',
        path: 'd:\\backup',
      );
      expect(localA.matches(localB), isTrue);
    });

    test('JSON 往返保留 id；未设置时输出与旧格式一致', () {
      const lan = SyncSnapshotTarget(
        kind: 'lan',
        name: '客厅电脑',
        path: 'Backup',
        id: 'fp-a',
      );
      final lanJson =
          jsonDecode(jsonEncode(lan.toJson())) as Map<String, dynamic>;
      expect(lanJson['id'], 'fp-a');
      final restored = SyncSnapshotTarget.fromJson(lanJson);
      expect(restored.id, 'fp-a');
      expect(restored.matches(lan), isTrue);

      const webdav = SyncSnapshotTarget(kind: 'webdav', name: 'NAS', path: 'a');
      expect(webdav.toJson().containsKey('id'), isFalse);
    });

    test('快照整体编解码保留网关头与三要素', () {
      final snapshot = SyncSnapshot(
        generatedAt: DateTime.utc(2026, 12, 15, 12),
        target: const SyncSnapshotTarget(
          kind: 'lan',
          name: '客厅电脑',
          path: 'Backup/Photos',
          id: 'fp-a',
        ),
        files: const {
          '2026/a.jpg': SyncEntry(
            size: 1234,
            mtime: '2026-12-01T08:30:00.000Z',
            md5: '9e107d9d372bb6826bd81d3542a419d6',
          ),
        },
      );
      final decoded = SyncSnapshot.decodeJson(
        utf8.encode(snapshot.encodeJson()),
      );
      expect(decoded.target?.kind, 'lan');
      expect(decoded.target?.id, 'fp-a');
      expect(decoded.files['2026/a.jpg']?.size, 1234);
      expect(decoded.files['2026/a.jpg']?.mtime, '2026-12-01T08:30:00.000Z');
      expect(
        decoded.files['2026/a.jpg']?.md5,
        '9e107d9d372bb6826bd81d3542a419d6',
      );
    });
  });
}
