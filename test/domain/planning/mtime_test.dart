import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/planning/mtime.dart';

void main() {
  test('秒级一致：亚毫秒差异不算改', () {
    final a = DateTime.utc(2026, 1, 1, 10, 0, 0, 100);
    final b = DateTime.utc(2026, 1, 1, 10, 0, 0, 900);

    expect(modifiedAtSecond(a, b), isFalse);
    expect(sameModifiedAtSecond(a, b), isTrue);
  });

  test('跨秒：哪怕只差 1 秒也算改', () {
    final a = DateTime.utc(2026, 1, 1, 10, 0, 0, 900);
    final b = DateTime.utc(2026, 1, 1, 10, 0, 1, 100);

    expect(modifiedAtSecond(a, b), isTrue);
    expect(sameModifiedAtSecond(a, b), isFalse);
  });

  test('任一侧缺失：不比，也不判改', () {
    final a = DateTime.utc(2026, 1, 1);

    expect(modifiedAtSecond(null, a), isFalse);
    expect(modifiedAtSecond(a, null), isFalse);
    expect(sameModifiedAtSecond(null, a), isFalse);
  });

  test('跨时区表示同一时刻：不判改', () {
    final local = DateTime.utc(2026, 1, 1, 10).toLocal();
    final utc = DateTime.utc(2026, 1, 1, 10);

    expect(modifiedAtSecond(local, utc), isFalse);
  });
}
