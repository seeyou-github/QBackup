import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/platform/windows_file_attributes.dart';

void main() {
  test('隐藏 + 系统属性判定为受保护的操作系统文件', () {
    expect(
      WindowsFileAttributes.isProtectedSystemAttributes(
        WindowsFileAttributes.attributeHidden |
            WindowsFileAttributes.attributeSystem,
      ),
      isTrue,
    );
    // DumpStack.log.tmp 这类还带 Archive 位，同样要过滤。
    expect(
      WindowsFileAttributes.isProtectedSystemAttributes(
        WindowsFileAttributes.attributeHidden |
            WindowsFileAttributes.attributeSystem |
            0x20,
      ),
      isTrue,
    );
  });

  test('仅隐藏或仅系统属性不按系统保护文件处理', () {
    expect(
      WindowsFileAttributes.isProtectedSystemAttributes(
        WindowsFileAttributes.attributeHidden,
      ),
      isFalse,
    );
    expect(
      WindowsFileAttributes.isProtectedSystemAttributes(
        WindowsFileAttributes.attributeSystem,
      ),
      isFalse,
    );
    expect(WindowsFileAttributes.isProtectedSystemAttributes(null), isFalse);
    expect(
      WindowsFileAttributes.isProtectedSystemAttributes(0xFFFFFFFF),
      isFalse,
    );
  });
}
