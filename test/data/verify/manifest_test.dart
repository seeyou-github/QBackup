import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/verify/manifest.dart';

void main() {
  test('JSON 往返保留条目字段', () {
    final manifest = VerifyManifest(
      taskId: 't1',
      generatedAt: DateTime.utc(2026, 12, 1, 8),
      files: const {
        'a.txt': ManifestFile(
          size: 3,
          mtime: '2026-12-01T08:00:00.000Z',
          sha256: 'aa',
        ),
        'b.txt': ManifestFile(size: 5, md5: 'bb'),
      },
    );

    final restored = VerifyManifest.fromJson(manifest.toJson());

    expect(restored.taskId, 't1');
    expect(restored.version, 1);
    expect(restored.generatedAt, DateTime.utc(2026, 12, 1, 8));
    expect(restored.files['a.txt']!.size, 3);
    expect(restored.files['a.txt']!.sha256, 'aa');
    expect(restored.files['a.txt']!.md5, isNull);
    expect(restored.files['b.txt']!.md5, 'bb');
  });

  test('gzip 编码可被解码', () {
    final manifest = VerifyManifest(
      taskId: 't2',
      generatedAt: DateTime.utc(2026, 12, 1),
      files: const {'x': ManifestFile(size: 1)},
    );

    final bytes = manifest.encode();
    expect(bytes, isNotEmpty);
    final restored = VerifyManifest.decode(bytes);

    expect(restored.taskId, 't2');
    expect(restored.files['x']!.size, 1);
  });

  test('清单路径位于任务根下的 .qbackup/manifest', () {
    expect(
      VerifyManifest.pathFor('t1'),
      '.qbackup/manifest/t1.manifest.json.gz',
    );
  });
}
