import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// 一次拖出松手位置的目标解析结果。
class WindowsDropTargetResult {
  const WindowsDropTargetResult({
    this.folder,
    this.windowClass = '',
    this.hwnd = 0,
  });

  /// 解析出的目标文件夹绝对路径；无法解析时为 null。
  final String? folder;

  /// 松手位置下顶层窗口的类名（日志用）。
  final String windowClass;

  /// 松手位置下顶层窗口句柄。
  final int hwnd;
}

/// 解析鼠标松手位置对应的目标文件夹（仅 Windows 有效）。
///
/// 桌面端把远端文件/文件夹拖出窗口后，需要知道用户把文件拖到了哪个文件夹，
/// 才能直接在进度页建下载任务、把内容下载到目标路径。解析顺序：
///
/// 1. 桌面（`Progman` / `WorkerW`）→ 用户桌面目录（`SHGetFolderPathW`）；
/// 2. 资源管理器（`CabinetWClass` / `ExploreWClass`）→ 通过 `IShellWindows`
///    找到对应窗口，读取 `Document.Folder.Self.Path`（失败再退回 `LocationURL`）；
/// 3. 其他窗口（第三方文件管理器等）→ 从窗口标题 / 子控件文本里找已存在的
///    文件夹路径（很多文件管理器会把当前目录写进标题或地址栏控件）；
/// 4. 最后再试一次 `IShellWindows`（覆盖被资源管理器宿主化的窗口）。
class WindowsDropTarget {
  WindowsDropTarget._();

  static const int _gaRoot = 2;
  static const int _csidlDesktopDirectory = 0x0010;
  static const int _csidlCommonDesktopDirectory = 0x0019;
  static const int _wmGetText = 0x000D;
  static const int _smtoAbortIfHung = 0x0002;
  static const int _coinitApartmentThreaded = 0x2;
  static const int _clsctxServer = 0x5;

  static const int _vtEmpty = 0;
  static const int _vtI2 = 2;
  static const int _vtI4 = 3;
  static const int _vtBstr = 8;
  static const int _vtDispatch = 9;
  static const int _vtUnknown = 13;
  static const int _vtUi4 = 19;
  static const int _vtI8 = 20;
  static const int _vtUi8 = 21;

  static const int _dispatchPropertyGet = 2;
  static const int _dispatchMethodOrPropertyGet = 3;

  static const int _dispidNotFound = -2147483648;

  static _DropTargetBindings? _cachedBindings;
  static bool _bindingsLoaded = false;
  static _DropTargetBindings? _activeBindings;
  static List<String>? _childTexts;

  static _DropTargetBindings? get _bindings {
    if (_bindingsLoaded) return _cachedBindings;
    _bindingsLoaded = true;
    _cachedBindings = _DropTargetBindings.open();
    return _cachedBindings;
  }

  /// 解析屏幕坐标（物理像素）[screenX], [screenY] 下的投放目标文件夹。
  static WindowsDropTargetResult resolve(int screenX, int screenY) {
    final bindings = _bindings;
    if (bindings == null) return const WindowsDropTargetResult();
    final point = calloc<_NativePoint>();
    int hwnd;
    int root;
    String windowClass;
    try {
      point.ref.x = screenX;
      point.ref.y = screenY;
      hwnd = bindings.windowFromPoint(point.ref);
      if (hwnd == 0) return const WindowsDropTargetResult();
      root = bindings.getAncestor(hwnd, _gaRoot);
      if (root == 0) root = hwnd;
      windowClass = _classNameOf(bindings, root);
    } on Object {
      return const WindowsDropTargetResult();
    } finally {
      calloc.free(point);
    }

    String? folder;
    if (_isDesktopClass(windowClass)) {
      folder = _desktopPath(bindings);
    } else {
      final isExplorer =
          windowClass == 'CabinetWClass' || windowClass == 'ExploreWClass';
      if (isExplorer) {
        folder = _shellFolderPath(bindings, root);
      }
      folder ??= _folderFromWindowTexts(bindings, root);
      if (!isExplorer) {
        folder ??= _shellFolderPath(bindings, root);
      }
    }
    return WindowsDropTargetResult(
      folder: folder,
      windowClass: windowClass,
      hwnd: root,
    );
  }

  // ------------------------------------------------------------ 桌面 / 资源管理器

  static bool _isDesktopClass(String className) =>
      className == 'Progman' ||
      className == 'WorkerW' ||
      className == 'SHELLDLL_DefView' ||
      className == 'SysListView32';

  static String? _desktopPath(_DropTargetBindings bindings) {
    for (final csidl in const [
      _csidlDesktopDirectory,
      _csidlCommonDesktopDirectory,
    ]) {
      final buffer = calloc<Uint16>(260);
      try {
        final hr = bindings.shGetFolderPath(0, csidl, 0, 0, buffer);
        if (hr != 0) continue;
        final path = _readUtf16Z(buffer, 260);
        final existing = _existingDirectory(path);
        if (existing != null) return existing;
      } finally {
        calloc.free(buffer);
      }
    }
    return null;
  }

  /// 通过 `IShellWindows` 取窗口当前所在目录。
  static String? _shellFolderPath(_DropTargetBindings bindings, int rootHwnd) {
    if (rootHwnd == 0) return null;
    final initHr = bindings.coInitializeEx(nullptr, _coinitApartmentThreaded);
    final shouldUninit = initHr == 0 || initHr == 1;
    final out = calloc<Pointer<Void>>();
    Pointer<Void>? shellWindows;
    try {
      final clsid = _allocGuid(0x9BA05972, 0xF6A8, 0x11CF, const [
        0xA4,
        0x42,
        0x00,
        0xA0,
        0xC9,
        0x0A,
        0x8F,
        0x39,
      ]);
      final iid = _allocGuid(0x00020400, 0x0000, 0x0000, const [
        0xC0,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x46,
      ]);
      final int hr;
      try {
        hr = bindings.coCreateInstance(clsid, nullptr, _clsctxServer, iid, out);
      } finally {
        calloc.free(clsid);
        calloc.free(iid);
      }
      if (hr != 0) return null;
      shellWindows = out.value;
      if (shellWindows == nullptr) return null;
      final count = _getInt(shellWindows, 'Count') ?? 0;
      for (var i = 0; i < count; i++) {
        final item = _callObject(shellWindows, 'Item', intArg: i);
        if (item == null) continue;
        try {
          final hwnd = _getInt(item.ptr, 'HWND') ?? 0;
          // IDispatch 里的 HWND 通常是 32 位（VT_I4），按低 32 位比较。
          if ((hwnd & 0xFFFFFFFF) != (rootHwnd & 0xFFFFFFFF)) continue;
          final path = _folderPathOfWindow(item.ptr);
          if (path != null) return path;
        } finally {
          item.release();
        }
      }
      return null;
    } on Object {
      return null;
    } finally {
      if (shellWindows != null) _releaseCom(shellWindows);
      calloc.free(out);
      if (shouldUninit) bindings.coUninitialize();
    }
  }

  static String? _folderPathOfWindow(Pointer<Void> window) {
    final document = _getObject(window, 'Document');
    if (document != null) {
      try {
        final folder = _getObject(document.ptr, 'Folder');
        if (folder != null) {
          try {
            final self = _getObject(folder.ptr, 'Self');
            if (self != null) {
              try {
                final path = _getString(self.ptr, 'Path');
                final existing = _existingDirectory(path ?? '');
                if (existing != null) return existing;
              } finally {
                self.release();
              }
            }
          } finally {
            folder.release();
          }
        }
      } finally {
        document.release();
      }
    }
    final locationUrl = _getString(window, 'LocationURL');
    if (locationUrl != null && locationUrl.toLowerCase().startsWith('file:')) {
      try {
        final path = Uri.parse(locationUrl).toFilePath(windows: true);
        final existing = _existingDirectory(path);
        if (existing != null) return existing;
      } on Object {
        // URL 解析失败：继续返回 null。
      }
    }
    return null;
  }

  // ------------------------------------------------------------ 窗口文本兜底

  static String? _folderFromWindowTexts(
    _DropTargetBindings bindings,
    int rootHwnd,
  ) {
    if (rootHwnd == 0) return null;
    final rootText = _windowText(bindings, rootHwnd);
    if (rootText.isNotEmpty) {
      final fromRoot = folderFromText(rootText);
      if (fromRoot != null) return fromRoot;
    }
    final texts = <String>[];
    _activeBindings = bindings;
    _childTexts = texts;
    try {
      final callback = Pointer.fromFunction<Int32 Function(IntPtr, IntPtr)>(
        _enumChildProc,
        1,
      );
      bindings.enumChildWindows(rootHwnd, callback.cast(), 0);
    } on Object {
      // 枚举子控件失败不影响后续兜底。
    } finally {
      _activeBindings = null;
      _childTexts = null;
    }
    for (final text in texts) {
      final folder = folderFromText(text);
      if (folder != null) return folder;
    }
    return null;
  }

  static int _enumChildProc(int hwnd, int lParam) {
    final bindings = _activeBindings;
    final texts = _childTexts;
    if (bindings == null || texts == null) return 0;
    // 第三方窗口的控件可能很多：限制枚举数量，避免一次拖出卡住主线程。
    if (texts.length >= 64) return 0;
    final text = _windowText(bindings, hwnd);
    if (text.isNotEmpty) texts.add(text);
    return 1;
  }

  /// 从一段窗口文本里提取已存在的文件夹路径（纯字符串逻辑，便于单测）。
  ///
  /// 覆盖「`C:\Download - Total Commander`」「`D:\Music (XYplorer)`」这类
  /// 把当前目录写进标题的第三方文件管理器；只接受真实存在的目录。
  @visibleForTesting
  static String? folderFromText(
    String text, {
    bool Function(String path)? exists,
  }) {
    final check = exists ?? _existingDirectoryPath;
    final pattern = RegExp(
      r'(?:[A-Za-z]:[\\/]|\\\\[^\\/:*?"<>|\r\n]+\\[^\\/:*?"<>|\r\n]+)',
    );
    for (final match in pattern.allMatches(text)) {
      final rest = text.substring(match.start);
      final candidates = <String>[];
      void add(String raw) {
        var value = raw.trim();
        value = value.replaceFirst(RegExp(r'''^[\s"'\(\[]+'''), '');
        value = value.replaceFirst(RegExp(r'''[\s"'\)\]\.,;:]+$'''), '');
        if (value.isEmpty) return;
        if (!candidates.contains(value)) candidates.add(value);
      }

      add(rest);
      for (final separator in const [
        ' - ',
        ' | ',
        ' — ',
        ' – ',
        ' :: ',
        ' (',
        ' [',
      ]) {
        final index = rest.indexOf(separator);
        if (index > 0) add(rest.substring(0, index));
      }
      for (final candidate in candidates) {
        if (check(candidate)) return candidate;
      }
    }
    return null;
  }

  // ------------------------------------------------------------ IDispatch 辅助

  static int _getDispid(Pointer<Void> obj, String name) {
    final wide = name.toNativeUtf16();
    final names = calloc<Pointer<Utf16>>(1);
    final dispid = calloc<Int32>();
    final nullIid = calloc<Uint8>(16);
    try {
      names[0] = wide;
      final fn = _vtable<_GetIDsOfNamesNative>(
        obj,
        5,
      ).asFunction<_GetIDsOfNamesDart>();
      final hr = fn(obj, nullIid, names, 1, 0, dispid);
      return hr == 0 ? dispid.value : _dispidNotFound;
    } on Object {
      return _dispidNotFound;
    } finally {
      calloc.free(wide);
      calloc.free(names);
      calloc.free(dispid);
      calloc.free(nullIid);
    }
  }

  static bool _invoke(
    Pointer<Void> obj,
    String name,
    int flags,
    Pointer<_Variant> result, {
    int? intArg,
  }) {
    final dispid = _getDispid(obj, name);
    if (dispid == _dispidNotFound) return false;
    final params = calloc<_DispParams>();
    Pointer<_Variant> arg = nullptr;
    final nullIid = calloc<Uint8>(16);
    try {
      if (intArg != null) {
        arg = calloc<_Variant>();
        arg.ref.vt = _vtI4;
        arg.ref.value = intArg;
        params.ref.rgvarg = arg;
        params.ref.cArgs = 1;
      }
      final fn = _vtable<_InvokeNative>(obj, 6).asFunction<_InvokeDart>();
      final hr = fn(
        obj,
        dispid,
        nullIid,
        0,
        flags,
        params,
        result,
        nullptr,
        nullptr,
      );
      return hr == 0;
    } on Object {
      return false;
    } finally {
      if (arg != nullptr) calloc.free(arg);
      calloc.free(params);
      calloc.free(nullIid);
    }
  }

  static int? _getInt(Pointer<Void> obj, String name) {
    final result = calloc<_Variant>();
    try {
      if (!_invoke(obj, name, _dispatchPropertyGet, result)) return null;
      final value = result.ref.value;
      return switch (result.ref.vt) {
        _vtI2 => value.toSigned(16),
        _vtI4 => value.toSigned(32),
        _vtUi4 => value & 0xFFFFFFFF,
        _vtI8 || _vtUi8 => value,
        _ => null,
      };
    } finally {
      _variantClear(result);
      calloc.free(result);
    }
  }

  static String? _getString(Pointer<Void> obj, String name) {
    final result = calloc<_Variant>();
    try {
      if (!_invoke(obj, name, _dispatchPropertyGet, result)) return null;
      if (result.ref.vt != _vtBstr) return null;
      final address = result.ref.value;
      if (address == 0) return null;
      final bstr = Pointer<Uint16>.fromAddress(address);
      final bindings = _bindings;
      final length = bindings == null ? 0 : bindings.sysStringLen(bstr);
      if (length <= 0) return '';
      return String.fromCharCodes([for (var i = 0; i < length; i++) bstr[i]]);
    } on Object {
      return null;
    } finally {
      _variantClear(result);
      calloc.free(result);
    }
  }

  static _ComObject? _getObject(Pointer<Void> obj, String name) {
    final result = calloc<_Variant>();
    try {
      if (!_invoke(obj, name, _dispatchPropertyGet, result)) return null;
      final vt = result.ref.vt;
      if (vt != _vtDispatch && vt != _vtUnknown) return null;
      final address = result.ref.value;
      if (address == 0) return null;
      // 所有权转移给调用方：清掉 vt 防止 VariantClear 提前 Release。
      result.ref.vt = _vtEmpty;
      final pointer = Pointer<Void>.fromAddress(address);
      if (vt == _vtDispatch) return _ComObject(pointer);
      final dispatch = _queryInterfaceDispatch(pointer);
      _releaseCom(pointer);
      return dispatch == nullptr ? null : _ComObject(dispatch);
    } on Object {
      return null;
    } finally {
      _variantClear(result);
      calloc.free(result);
    }
  }

  static _ComObject? _callObject(
    Pointer<Void> obj,
    String name, {
    int? intArg,
  }) {
    final result = calloc<_Variant>();
    try {
      if (!_invoke(
        obj,
        name,
        _dispatchMethodOrPropertyGet,
        result,
        intArg: intArg,
      )) {
        return null;
      }
      if (result.ref.vt != _vtDispatch) return null;
      final address = result.ref.value;
      if (address == 0) return null;
      result.ref.vt = _vtEmpty;
      return _ComObject(Pointer<Void>.fromAddress(address));
    } on Object {
      return null;
    } finally {
      _variantClear(result);
      calloc.free(result);
    }
  }

  static Pointer<Void> _queryInterfaceDispatch(Pointer<Void> obj) {
    final iid = _allocGuid(0x00020400, 0x0000, 0x0000, const [
      0xC0,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
      0x46,
    ]);
    final out = calloc<Pointer<Void>>();
    try {
      final fn = _vtable<_QueryInterfaceNative>(
        obj,
        0,
      ).asFunction<_QueryInterfaceDart>();
      final hr = fn(obj, iid.cast<Uint8>(), out);
      return hr == 0 ? out.value : nullptr;
    } on Object {
      return nullptr;
    } finally {
      calloc.free(iid);
      calloc.free(out);
    }
  }

  static void _releaseCom(Pointer<Void> obj) {
    if (obj == nullptr) return;
    try {
      final fn = _vtable<_ReleaseNative>(obj, 2).asFunction<_ReleaseDart>();
      fn(obj);
    } on Object {
      // 释放失败忽略。
    }
  }

  static void _variantClear(Pointer<_Variant> variant) {
    final bindings = _bindings;
    if (bindings == null) return;
    try {
      bindings.variantClear(variant);
    } on Object {
      // VariantClear 失败忽略。
    }
  }

  static Pointer<NativeFunction<T>> _vtable<T extends Function>(
    Pointer<Void> obj,
    int slot,
  ) {
    final vtableAddress = obj.cast<IntPtr>().value;
    final functionAddress = Pointer<IntPtr>.fromAddress(vtableAddress)[slot];
    return Pointer<NativeFunction<T>>.fromAddress(functionAddress);
  }

  // ------------------------------------------------------------ 小工具

  static String _classNameOf(_DropTargetBindings bindings, int hwnd) {
    if (hwnd == 0) return '';
    final buffer = calloc<Uint16>(256);
    try {
      final length = bindings.getClassName(hwnd, buffer, 256);
      if (length <= 0) return '';
      return String.fromCharCodes([for (var i = 0; i < length; i++) buffer[i]]);
    } on Object {
      return '';
    } finally {
      calloc.free(buffer);
    }
  }

  static String _windowText(_DropTargetBindings bindings, int hwnd) {
    if (hwnd == 0) return '';
    final buffer = calloc<Uint16>(1024);
    final result = calloc<IntPtr>();
    try {
      final ok = bindings.sendMessageTimeout(
        hwnd,
        _wmGetText,
        1024,
        buffer.address,
        _smtoAbortIfHung,
        40,
        result,
      );
      var length = ok == 0 ? 0 : result.value;
      if (length <= 0) {
        length = bindings.getWindowText(hwnd, buffer, 1024);
      }
      if (length <= 0) return '';
      if (length > 1023) length = 1023;
      return String.fromCharCodes([for (var i = 0; i < length; i++) buffer[i]]);
    } on Object {
      return '';
    } finally {
      calloc.free(buffer);
      calloc.free(result);
    }
  }

  static String _readUtf16Z(Pointer<Uint16> buffer, int maxLength) {
    final units = <int>[];
    for (var i = 0; i < maxLength; i++) {
      final unit = buffer[i];
      if (unit == 0) break;
      units.add(unit);
    }
    return String.fromCharCodes(units);
  }

  static String? _existingDirectory(String path) {
    final value = path.trim();
    if (value.isEmpty) return null;
    try {
      if (Directory(value).existsSync()) return value;
    } on Object {
      // 非法路径按不存在处理。
    }
    return null;
  }

  static bool _existingDirectoryPath(String path) =>
      _existingDirectory(path) != null;

  static Pointer<_Guid> _allocGuid(
    int data1,
    int data2,
    int data3,
    List<int> data4,
  ) {
    final guid = calloc<_Guid>();
    guid.ref.data1 = data1;
    guid.ref.data2 = data2;
    guid.ref.data3 = data3;
    for (var i = 0; i < 8; i++) {
      guid.ref.data4[i] = i < data4.length ? data4[i] : 0;
    }
    return guid;
  }
}

class _ComObject {
  _ComObject(this.ptr);

  final Pointer<Void> ptr;

  void release() => WindowsDropTarget._releaseCom(ptr);
}

// ------------------------------------------------------------ 原生结构

final class _NativePoint extends Struct {
  @Int32()
  external int x;

  @Int32()
  external int y;
}

final class _Guid extends Struct {
  @Uint32()
  external int data1;

  @Uint16()
  external int data2;

  @Uint16()
  external int data3;

  @Array(8)
  external Array<Uint8> data4;
}

/// `VARIANT`（x64 24 字节）：vt + 3 个保留字 + 16 字节 union。
final class _Variant extends Struct {
  @Uint16()
  external int vt;

  @Uint16()
  external int reserved1;

  @Uint16()
  external int reserved2;

  @Uint16()
  external int reserved3;

  @IntPtr()
  external int value;

  @IntPtr()
  external int valueHigh;
}

final class _DispParams extends Struct {
  external Pointer<_Variant> rgvarg;
  external Pointer<Int32> rgdispidNamedArgs;

  @Uint32()
  external int cArgs;

  @Uint32()
  external int cNamedArgs;
}

// ------------------------------------------------------------ 原生签名

typedef _WindowFromPointNative = IntPtr Function(_NativePoint point);
typedef _WindowFromPointDart = int Function(_NativePoint point);
typedef _GetAncestorNative = IntPtr Function(IntPtr hwnd, Uint32 flags);
typedef _GetAncestorDart = int Function(int hwnd, int flags);
typedef _GetClassNameNative = Int32 Function(
  IntPtr hwnd,
  Pointer<Uint16> buffer,
  Int32 maxCount,
);
typedef _GetClassNameDart = int Function(
  int hwnd,
  Pointer<Uint16> buffer,
  int maxCount,
);
typedef _GetWindowTextNative = Int32 Function(
  IntPtr hwnd,
  Pointer<Uint16> buffer,
  Int32 maxCount,
);
typedef _GetWindowTextDart = int Function(
  int hwnd,
  Pointer<Uint16> buffer,
  int maxCount,
);
typedef _SendMessageTimeoutNative = IntPtr Function(
  IntPtr hwnd,
  Uint32 message,
  IntPtr wParam,
  IntPtr lParam,
  Uint32 flags,
  Uint32 timeout,
  Pointer<IntPtr> result,
);
typedef _SendMessageTimeoutDart = int Function(
  int hwnd,
  int message,
  int wParam,
  int lParam,
  int flags,
  int timeout,
  Pointer<IntPtr> result,
);
typedef _EnumChildWindowsNative = Int32 Function(
  IntPtr parent,
  Pointer<Void> callback,
  IntPtr lParam,
);
typedef _EnumChildWindowsDart = int Function(
  int parent,
  Pointer<Void> callback,
  int lParam,
);
typedef _ShGetFolderPathNative = Int32 Function(
  IntPtr hwnd,
  Int32 csidl,
  IntPtr token,
  Uint32 flags,
  Pointer<Uint16> path,
);
typedef _ShGetFolderPathDart = int Function(
  int hwnd,
  int csidl,
  int token,
  int flags,
  Pointer<Uint16> path,
);
typedef _CoInitializeExNative = Int32 Function(
  Pointer<Void> reserved,
  Uint32 coinit,
);
typedef _CoInitializeExDart = int Function(Pointer<Void> reserved, int coinit);
typedef _CoUninitializeNative = Void Function();
typedef _CoUninitializeDart = void Function();
typedef _CoCreateInstanceNative = Int32 Function(
  Pointer<_Guid> clsid,
  Pointer<Void> outer,
  Uint32 clsContext,
  Pointer<_Guid> iid,
  Pointer<Pointer<Void>> out,
);
typedef _CoCreateInstanceDart = int Function(
  Pointer<_Guid> clsid,
  Pointer<Void> outer,
  int clsContext,
  Pointer<_Guid> iid,
  Pointer<Pointer<Void>> out,
);
typedef _SysStringLenNative = Uint32 Function(Pointer<Uint16> bstr);
typedef _SysStringLenDart = int Function(Pointer<Uint16> bstr);
typedef _VariantClearNative = Int32 Function(Pointer<_Variant> variant);
typedef _VariantClearDart = int Function(Pointer<_Variant> variant);

typedef _GetIDsOfNamesNative = Int32 Function(
  Pointer<Void> self,
  Pointer<Uint8> riid,
  Pointer<Pointer<Utf16>> names,
  Uint32 count,
  Uint32 lcid,
  Pointer<Int32> dispid,
);
typedef _GetIDsOfNamesDart = int Function(
  Pointer<Void> self,
  Pointer<Uint8> riid,
  Pointer<Pointer<Utf16>> names,
  int count,
  int lcid,
  Pointer<Int32> dispid,
);
typedef _InvokeNative = Int32 Function(
  Pointer<Void> self,
  Int32 dispid,
  Pointer<Uint8> riid,
  Uint32 lcid,
  Uint16 flags,
  Pointer<_DispParams> params,
  Pointer<_Variant> result,
  Pointer<Void> excepInfo,
  Pointer<Uint32> argErr,
);
typedef _InvokeDart = int Function(
  Pointer<Void> self,
  int dispid,
  Pointer<Uint8> riid,
  int lcid,
  int flags,
  Pointer<_DispParams> params,
  Pointer<_Variant> result,
  Pointer<Void> excepInfo,
  Pointer<Uint32> argErr,
);
typedef _QueryInterfaceNative = Int32 Function(
  Pointer<Void> self,
  Pointer<Uint8> riid,
  Pointer<Pointer<Void>> out,
);
typedef _QueryInterfaceDart = int Function(
  Pointer<Void> self,
  Pointer<Uint8> riid,
  Pointer<Pointer<Void>> out,
);
typedef _ReleaseNative = Uint32 Function(Pointer<Void> self);
typedef _ReleaseDart = int Function(Pointer<Void> self);

class _DropTargetBindings {
  _DropTargetBindings._({
    required this.windowFromPoint,
    required this.getAncestor,
    required this.getClassName,
    required this.getWindowText,
    required this.sendMessageTimeout,
    required this.enumChildWindows,
    required this.shGetFolderPath,
    required this.coInitializeEx,
    required this.coUninitialize,
    required this.coCreateInstance,
    required this.sysStringLen,
    required this.variantClear,
  });

  final _WindowFromPointDart windowFromPoint;
  final _GetAncestorDart getAncestor;
  final _GetClassNameDart getClassName;
  final _GetWindowTextDart getWindowText;
  final _SendMessageTimeoutDart sendMessageTimeout;
  final _EnumChildWindowsDart enumChildWindows;
  final _ShGetFolderPathDart shGetFolderPath;
  final _CoInitializeExDart coInitializeEx;
  final _CoUninitializeDart coUninitialize;
  final _CoCreateInstanceDart coCreateInstance;
  final _SysStringLenDart sysStringLen;
  final _VariantClearDart variantClear;

  static _DropTargetBindings? open() {
    if (!Platform.isWindows) return null;
    try {
      final user32 = DynamicLibrary.open('user32.dll');
      final shell32 = DynamicLibrary.open('shell32.dll');
      final ole32 = DynamicLibrary.open('ole32.dll');
      final oleaut32 = DynamicLibrary.open('oleaut32.dll');
      return _DropTargetBindings._(
        windowFromPoint: user32
            .lookupFunction<_WindowFromPointNative, _WindowFromPointDart>(
              'WindowFromPoint',
            ),
        getAncestor: user32
            .lookupFunction<_GetAncestorNative, _GetAncestorDart>(
              'GetAncestor',
            ),
        getClassName: user32
            .lookupFunction<_GetClassNameNative, _GetClassNameDart>(
              'GetClassNameW',
            ),
        getWindowText: user32
            .lookupFunction<_GetWindowTextNative, _GetWindowTextDart>(
              'GetWindowTextW',
            ),
        sendMessageTimeout: user32
            .lookupFunction<_SendMessageTimeoutNative, _SendMessageTimeoutDart>(
              'SendMessageTimeoutW',
            ),
        enumChildWindows: user32
            .lookupFunction<_EnumChildWindowsNative, _EnumChildWindowsDart>(
              'EnumChildWindows',
            ),
        shGetFolderPath: shell32
            .lookupFunction<_ShGetFolderPathNative, _ShGetFolderPathDart>(
              'SHGetFolderPathW',
            ),
        coInitializeEx: ole32
            .lookupFunction<_CoInitializeExNative, _CoInitializeExDart>(
              'CoInitializeEx',
            ),
        coUninitialize: ole32
            .lookupFunction<_CoUninitializeNative, _CoUninitializeDart>(
              'CoUninitialize',
            ),
        coCreateInstance: ole32
            .lookupFunction<_CoCreateInstanceNative, _CoCreateInstanceDart>(
              'CoCreateInstance',
            ),
        sysStringLen: oleaut32
            .lookupFunction<_SysStringLenNative, _SysStringLenDart>(
              'SysStringLen',
            ),
        variantClear: oleaut32
            .lookupFunction<_VariantClearNative, _VariantClearDart>(
              'VariantClear',
            ),
      );
    } on Object {
      return null;
    }
  }
}
