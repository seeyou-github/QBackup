import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/platform/windows_drop_target.dart';

void main() {
  bool Function(String) existsIn(Set<String> existing) =>
      (path) => existing.contains(path);

  test('从资源管理器 / 第三方文件管理器窗口标题里提取文件夹路径', () {
    const existing = {r'C:\Download', r'D:\Music'};
    expect(
      WindowsDropTarget.folderFromText(
        r'Download - Total Commander',
        exists: existsIn({r'C:\Download'}),
      ),
      isNull,
    );
    expect(
      WindowsDropTarget.folderFromText(
        r'C:\Download - Total Commander',
        exists: existsIn(existing),
      ),
      r'C:\Download',
    );
    expect(
      WindowsDropTarget.folderFromText(
        r'D:\Music (XYplorer)',
        exists: existsIn(existing),
      ),
      r'D:\Music',
    );
    expect(
      WindowsDropTarget.folderFromText(
        r'D:\Music - Directory Opus',
        exists: existsIn(existing),
      ),
      r'D:\Music',
    );
  });

  test('不存在的目录与无路径文本不误判', () {
    expect(
      WindowsDropTarget.folderFromText(
        r'C:\NotThere - Foo',
        exists: existsIn({r'C:\Download'}),
      ),
      isNull,
    );
    expect(
      WindowsDropTarget.folderFromText(
        'Settings',
        exists: existsIn({r'C:\Download'}),
      ),
      isNull,
    );
    expect(
      WindowsDropTarget.folderFromText(
        r'C:\Download, - Files',
        exists: existsIn({r'C:\Download'}),
      ),
      r'C:\Download',
    );
  });

  test('支持 UNC 共享路径与引号包裹的路径', () {
    const unc = r'\\server\share\folder';
    expect(
      WindowsDropTarget.folderFromText(
        r'"\\server\share\folder" - Files',
        exists: existsIn({unc}),
      ),
      unc,
    );
  });
}
