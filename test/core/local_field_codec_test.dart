import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/security/local_field_codec.dart';

void main() {
  test('密封后能原样解回（含中文与特殊字符）', () {
    const plain = 'p@ss w0rd / 中文 ';
    final sealed = sealField(plain);

    expect(sealed, startsWith('qb1:'));
    expect(sealed, isNot(contains(plain)));
    expect(unsealField(sealed), plain);
  });

  test('空值不产生密文', () {
    expect(sealField(''), '');
    expect(unsealField(''), '');
  });

  test('同一明文两次密封结果不同（随机 IV）', () {
    expect(sealField('same'), isNot(sealField('same')));
  });

  test('历史明文原样返回，损坏内容退回空串', () {
    // 老版本写的是明文/引用键，不能因为换了编码就读不出来。
    expect(unsealField('legacy-plain'), 'legacy-plain');
    expect(unsealField('qb1:这不是合法载荷'), '');
  });
}
