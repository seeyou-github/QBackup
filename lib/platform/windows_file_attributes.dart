import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Windows 文件属性读取（仅 Windows 可用）。
///
/// Dart 的 `FileStat` 拿不到隐藏 / 系统属性，局域网共享根目录列目录时只能靠
/// 文件名清单兜底，会漏掉 `DumpStack.log.tmp` 这类不在常见名单里的系统文件。
/// 这里直接调 `GetFileAttributesW`，按 Explorer「隐藏受保护的操作系统文件」
/// 的口径过滤：同时带「隐藏」与「系统」属性的条目。
class WindowsFileAttributes {
  WindowsFileAttributes._();

  static const int attributeHidden = 0x2;
  static const int attributeSystem = 0x4;
  static const int _invalidAttributes = 0xFFFFFFFF;

  static _GetFileAttributesDart? _looked;

  static _GetFileAttributesDart? get _getAttributes {
    if (_looked != null) return _looked;
    if (!Platform.isWindows) return null;
    try {
      final library = DynamicLibrary.open('kernel32.dll');
      _looked = library
          .lookupFunction<_GetFileAttributesNative, _GetFileAttributesDart>(
            'GetFileAttributesW',
          );
    } on Object {
      _looked = null;
    }
    return _looked;
  }

  /// 读取路径的 Windows 文件属性位；非 Windows 或读取失败返回 null。
  static int? attributesOf(String path) {
    final getAttributes = _getAttributes;
    if (getAttributes == null) return null;
    final wide = path.toNativeUtf16();
    try {
      final attributes = getAttributes(wide);
      if (attributes == _invalidAttributes) return null;
      return attributes;
    } finally {
      calloc.free(wide);
    }
  }

  /// 属性位是否属于 Explorer 口径的「受保护的操作系统文件」。
  ///
  /// 单独隐藏（普通隐藏文件）或单独系统属性都不算；两者同时具备才是系统保护
  /// 文件（`DumpStack.log.tmp`、`pagefile.sys`、`System Volume Information`
  /// 等都是 Hidden + System）。
  static bool isProtectedSystemAttributes(int? attributes) {
    if (attributes == null || attributes == _invalidAttributes) return false;
    return (attributes & attributeHidden) != 0 &&
        (attributes & attributeSystem) != 0;
  }

  /// 路径是否为受保护的操作系统文件；非 Windows 恒为 false。
  static bool isProtectedSystemPath(String path) =>
      isProtectedSystemAttributes(attributesOf(path));
}

typedef _GetFileAttributesNative = Uint32 Function(Pointer<Utf16> fileName);

typedef _GetFileAttributesDart = int Function(Pointer<Utf16> fileName);
