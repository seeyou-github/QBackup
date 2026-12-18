import 'dart:ffi';
import 'dart:io';
import 'dart:ui';

import 'package:ffi/ffi.dart';

/// 读取鼠标左键状态、光标屏幕坐标与主窗口客户区矩形（仅 Windows 有效）。
///
/// 远端文件拖出到资源管理器前要先异步下载到临时目录，这期间用户可能已经把
/// 鼠标拖出应用窗口。Flutter 的指针事件在窗口外并不可靠（引擎未必捕获鼠标），
/// 所以拖出流程用系统状态判断「按键是否还按着」「光标是否还在窗口内」，
/// 而不是依赖 `PointerMoveEvent` / `PointerUpEvent`。
class WindowsPointerProbe {
  WindowsPointerProbe._();

  static const int _vkLButton = 0x01;
  static const int _gaRoot = 2;
  static const String _runnerWindowClass = 'FLUTTER_RUNNER_WIN32_WINDOW';

  static _ProbeBindings? _cachedBindings;
  static bool _bindingsLoaded = false;
  static int _cachedHwnd = 0;

  static _ProbeBindings? _activeBindings;
  static int _enumMatchedHwnd = 0;
  static int _enumFallbackHwnd = 0;

  static _ProbeBindings? get _bindings {
    if (_bindingsLoaded) return _cachedBindings;
    _bindingsLoaded = true;
    _cachedBindings = _ProbeBindings.open();
    return _cachedBindings;
  }

  /// 鼠标左键当前是否按下；非 Windows 或读取失败返回 false。
  static bool isPrimaryButtonDown() {
    final bindings = _bindings;
    if (bindings == null) return false;
    final state = bindings.getAsyncKeyState(_vkLButton);
    return (state & 0x8000) != 0;
  }

  /// 光标当前位置（屏幕物理像素）；非 Windows 或读取失败返回 null。
  static Offset? cursorPosition() {
    final bindings = _bindings;
    if (bindings == null) return null;
    final point = calloc<Int32>(2);
    try {
      if (bindings.getCursorPos(point) == 0) return null;
      return Offset(point[0].toDouble(), point[1].toDouble());
    } finally {
      calloc.free(point);
    }
  }

  /// 主窗口客户区在屏幕上的矩形（物理像素）；拿不到返回 null。
  static Rect? clientRectOnScreen() {
    final bindings = _bindings;
    if (bindings == null) return null;
    final hwnd = _mainWindow(bindings);
    if (hwnd == 0) return null;
    final rect = calloc<Int32>(4);
    final point = calloc<Int32>(2);
    try {
      if (bindings.getClientRect(hwnd, rect) == 0) return null;
      if (bindings.clientToScreen(hwnd, point) == 0) return null;
      final width = rect[2] - rect[0];
      final height = rect[3] - rect[1];
      if (width <= 0 || height <= 0) return null;
      return Rect.fromLTWH(
        point[0].toDouble(),
        point[1].toDouble(),
        width.toDouble(),
        height.toDouble(),
      );
    } finally {
      calloc.free(rect);
      calloc.free(point);
    }
  }

  /// 光标是否在应用窗口客户区内；无法判断时返回 null。
  static bool? isCursorInsideClient() {
    final rect = clientRectOnScreen();
    final cursor = cursorPosition();
    if (rect == null || cursor == null) return null;
    return rect.contains(cursor);
  }

  /// 屏幕坐标 [point]（物理像素）下的顶层窗口句柄；拿不到返回 0。
  ///
  /// 拖出投放时记下目标窗口，下载完成后自动补投放前用它确认「原来那个窗口
  /// 还在原处」（桌面 / 资源管理器 / 第三方文件管理器），避免文件被投到别处。
  static int rootWindowAt(Offset point) {
    final bindings = _bindings;
    if (bindings == null) return 0;
    final pt = calloc<_NativePoint>();
    try {
      pt.ref.x = point.dx.round();
      pt.ref.y = point.dy.round();
      final hwnd = bindings.windowFromPoint(pt.ref);
      if (hwnd == 0) return 0;
      final root = bindings.getAncestor(hwnd, _gaRoot);
      return root != 0 ? root : hwnd;
    } on Object {
      return 0;
    } finally {
      calloc.free(pt);
    }
  }

  /// 窗口类名（日志用）；拿不到返回空串。
  static String classNameOf(int hwnd) {
    final bindings = _bindings;
    if (bindings == null || hwnd == 0) return '';
    final buffer = calloc<Uint16>(256);
    try {
      final length = bindings.getClassNameW(hwnd, buffer, 256);
      if (length <= 0) return '';
      return String.fromCharCodes([for (var i = 0; i < length; i++) buffer[i]]);
    } on Object {
      return '';
    } finally {
      calloc.free(buffer);
    }
  }

  static int _mainWindow(_ProbeBindings bindings) {
    if (_cachedHwnd != 0 && bindings.isWindow(_cachedHwnd) != 0) {
      return _cachedHwnd;
    }
    _activeBindings = bindings;
    _enumMatchedHwnd = 0;
    _enumFallbackHwnd = 0;
    try {
      final callback = Pointer.fromFunction<Int32 Function(IntPtr, IntPtr)>(
        _enumWindowsProc,
        1,
      );
      bindings.enumWindows(callback.cast(), 0);
    } finally {
      _activeBindings = null;
    }
    _cachedHwnd = _enumMatchedHwnd != 0 ? _enumMatchedHwnd : _enumFallbackHwnd;
    return _cachedHwnd;
  }

  static int _enumWindowsProc(int hwnd, int lParam) {
    final bindings = _activeBindings;
    if (bindings == null) return 0;
    final processId = calloc<Uint32>(1);
    try {
      bindings.getWindowThreadProcessId(hwnd, processId);
      if (processId.value != pid) return 1;
    } finally {
      calloc.free(processId);
    }
    if (bindings.isWindowVisible(hwnd) == 0) return 1;
    final buffer = calloc<Uint16>(256);
    try {
      final length = bindings.getClassNameW(hwnd, buffer, 256);
      if (length <= 0) return 1;
      if (_classNameEquals(buffer, length, _runnerWindowClass)) {
        _enumMatchedHwnd = hwnd;
        return 0;
      }
      if (_enumFallbackHwnd == 0) _enumFallbackHwnd = hwnd;
    } finally {
      calloc.free(buffer);
    }
    return 1;
  }

  static bool _classNameEquals(
    Pointer<Uint16> buffer,
    int length,
    String expected,
  ) {
    if (length != expected.length) return false;
    for (var i = 0; i < length; i++) {
      if (buffer[i] != expected.codeUnitAt(i)) return false;
    }
    return true;
  }
}

class _ProbeBindings {
  _ProbeBindings._({
    required this.getAsyncKeyState,
    required this.getCursorPos,
    required this.enumWindows,
    required this.getWindowThreadProcessId,
    required this.getClassNameW,
    required this.isWindowVisible,
    required this.getClientRect,
    required this.clientToScreen,
    required this.isWindow,
    required this.windowFromPoint,
    required this.getAncestor,
  });

  final int Function(int vKey) getAsyncKeyState;
  final int Function(Pointer<Int32> point) getCursorPos;
  final int Function(Pointer<Void> callback, int lParam) enumWindows;
  final int Function(int hwnd, Pointer<Uint32> processId)
  getWindowThreadProcessId;
  final int Function(int hwnd, Pointer<Uint16> buffer, int maxCount)
  getClassNameW;
  final int Function(int hwnd) isWindowVisible;
  final int Function(int hwnd, Pointer<Int32> rect) getClientRect;
  final int Function(int hwnd, Pointer<Int32> point) clientToScreen;
  final int Function(int hwnd) isWindow;
  final int Function(_NativePoint point) windowFromPoint;
  final int Function(int hwnd, int flags) getAncestor;

  static _ProbeBindings? open() {
    if (!Platform.isWindows) return null;
    try {
      final library = DynamicLibrary.open('user32.dll');
      return _ProbeBindings._(
        getAsyncKeyState: library
            .lookupFunction<_GetAsyncKeyStateNative, _GetAsyncKeyStateDart>(
              'GetAsyncKeyState',
            ),
        getCursorPos: library
            .lookupFunction<_GetCursorPosNative, _GetCursorPosDart>(
              'GetCursorPos',
            ),
        enumWindows: library
            .lookupFunction<_EnumWindowsNative, _EnumWindowsDart>(
              'EnumWindows',
            ),
        getWindowThreadProcessId: library
            .lookupFunction<
              _GetWindowThreadProcessIdNative,
              _GetWindowThreadProcessIdDart
            >('GetWindowThreadProcessId'),
        getClassNameW: library
            .lookupFunction<_GetClassNameNative, _GetClassNameDart>(
              'GetClassNameW',
            ),
        isWindowVisible: library
            .lookupFunction<_IsWindowVisibleNative, _IsWindowVisibleDart>(
              'IsWindowVisible',
            ),
        getClientRect: library
            .lookupFunction<_GetClientRectNative, _GetClientRectDart>(
              'GetClientRect',
            ),
        clientToScreen: library
            .lookupFunction<_ClientToScreenNative, _ClientToScreenDart>(
              'ClientToScreen',
            ),
        isWindow: library.lookupFunction<_IsWindowNative, _IsWindowDart>(
          'IsWindow',
        ),
        windowFromPoint: library
            .lookupFunction<_WindowFromPointNative, _WindowFromPointDart>(
              'WindowFromPoint',
            ),
        getAncestor: library
            .lookupFunction<_GetAncestorNative, _GetAncestorDart>(
              'GetAncestor',
            ),
      );
    } on Object {
      return null;
    }
  }
}

/// `POINT`：两个 32 位有符号整数。
final class _NativePoint extends Struct {
  @Int32()
  external int x;

  @Int32()
  external int y;
}

typedef _WindowFromPointNative = IntPtr Function(_NativePoint point);
typedef _WindowFromPointDart = int Function(_NativePoint point);
typedef _GetAncestorNative = IntPtr Function(IntPtr hwnd, Uint32 flags);
typedef _GetAncestorDart = int Function(int hwnd, int flags);

typedef _GetAsyncKeyStateNative = Int16 Function(Int32 vKey);
typedef _GetAsyncKeyStateDart = int Function(int vKey);

typedef _GetCursorPosNative = Int32 Function(Pointer<Int32> point);
typedef _GetCursorPosDart = int Function(Pointer<Int32> point);

typedef _EnumWindowsNative = Int32 Function(
  Pointer<Void> callback,
  IntPtr lParam,
);
typedef _EnumWindowsDart = int Function(Pointer<Void> callback, int lParam);

typedef _GetWindowThreadProcessIdNative = Uint32 Function(
  IntPtr hwnd,
  Pointer<Uint32> processId,
);
typedef _GetWindowThreadProcessIdDart = int Function(
  int hwnd,
  Pointer<Uint32> processId,
);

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

typedef _IsWindowVisibleNative = Int32 Function(IntPtr hwnd);
typedef _IsWindowVisibleDart = int Function(int hwnd);

typedef _GetClientRectNative = Int32 Function(IntPtr hwnd, Pointer<Int32> rect);
typedef _GetClientRectDart = int Function(int hwnd, Pointer<Int32> rect);

typedef _ClientToScreenNative = Int32 Function(
  IntPtr hwnd,
  Pointer<Int32> point,
);
typedef _ClientToScreenDart = int Function(int hwnd, Pointer<Int32> point);

typedef _IsWindowNative = Int32 Function(IntPtr hwnd);
typedef _IsWindowDart = int Function(int hwnd);
