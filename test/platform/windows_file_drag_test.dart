import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/platform/windows_file_drag.dart';

List<int> _utf16Units(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final units = <int>[];
  for (var offset = 20; offset < bytes.length; offset += 2) {
    units.add(data.getUint16(offset, Endian.little));
  }
  return units;
}

void main() {
  test('DROPFILES 头字段正确，单路径以双 NUL 结尾', () {
    final bytes = WindowsFileDrag.encodeDropFiles([r'C:\tmp\a.txt']);
    final data = ByteData.sublistView(bytes);

    expect(data.getUint32(0, Endian.little), 20, reason: 'pFiles 指向路径列表');
    expect(data.getUint32(4, Endian.little), 0, reason: 'pt.x');
    expect(data.getUint32(8, Endian.little), 0, reason: 'pt.y');
    expect(data.getUint32(12, Endian.little), 0, reason: 'fNC');
    expect(data.getUint32(16, Endian.little), 1, reason: 'fWide = TRUE');
    expect(_utf16Units(bytes), [...r'C:\tmp\a.txt'.codeUnits, 0, 0]);
  });

  test('多路径以单 NUL 分隔、末尾双 NUL 结束', () {
    final bytes = WindowsFileDrag.encodeDropFiles(['C:/a', 'D:/b']);
    expect(_utf16Units(bytes), [
      ...'C:/a'.codeUnits,
      0,
      ...'D:/b'.codeUnits,
      0,
      0,
    ]);
  });

  test('非 ASCII 路径按 UTF-16 编码写入', () {
    const path = r'D:\临时\报告.txt';
    final bytes = WindowsFileDrag.encodeDropFiles([path]);
    expect(_utf16Units(bytes), [...path.codeUnits, 0, 0]);
  });
}
