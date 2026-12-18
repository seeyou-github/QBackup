import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// 一次 Windows 文件拖出（OLE `DoDragDrop`）的结果。
class WindowsFileDragResult {
  const WindowsFileDragResult({
    required this.started,
    required this.accepted,
    required this.hr,
    required this.effect,
    this.error,
  });

  factory WindowsFileDragResult.failed(String error, {int hr = 0}) =>
      WindowsFileDragResult(
        started: false,
        accepted: false,
        hr: hr,
        effect: 0,
        error: error,
      );

  /// 是否真正进入了 OLE 拖拽循环（`DRAGDROP_S_DROP` / `DRAGDROP_S_CANCEL`）。
  final bool started;

  /// 目标窗口是否接收了这次投放（`DRAGDROP_S_DROP` 且效果非 NONE）。
  final bool accepted;

  /// `DoDragDrop` 的 HRESULT（或 `OleInitialize` 的返回值）。
  final int hr;

  /// `DoDragDrop` 回写的最终 DROPEFFECT。
  final int effect;

  /// 失败阶段标识（`oleInitialize` / `createHdrop` / 异常文本等）。
  final String? error;

  @override
  String toString() =>
      'WindowsFileDragResult(started: $started, accepted: $accepted, '
      'hr: 0x${(hr & 0xFFFFFFFF).toRadixString(16)}, effect: $effect'
      '${error == null ? '' : ', error: $error'})';
}

/// Windows 原生 OLE 文件拖出（`CF_HDROP`），纯 Dart FFI 实现。
///
/// 与第三方 `win_drag_source` 相比，这里按 Win32/COM 规范自己实现最小可用的
/// `IDataObject` + `IDropSource`：
///
/// - `FORMATETC.cfFormat` 按 `WORD`（2 字节）读取，不把结构体填充字节算进格式号；
/// - 同时提供 `CF_HDROP` 与 `Preferred DropEffect = DROPEFFECT_COPY`，
///   并实现 `EnumFormatEtc`，资源管理器 / 第三方文件管理器都能正常识别；
/// - 支持一次拖出多个路径（多选条目），`DROPFILES` 里写多段以双 NUL 结尾的路径；
/// - 不创建自绘幽灵窗口（避免顶层透明窗口干扰拖放命中测试），拖拽光标交给系统；
/// - 返回完整 HRESULT 与 DROPEFFECT，调用方可以记录日志并提示失败。
///
/// `DoDragDrop` 会阻塞调用线程直到用户松开鼠标或取消；必须由主线程（STA）调用。
class WindowsFileDrag {
  WindowsFileDrag._();

  // ------------------------------------------------------------ 常量

  static const int _sOk = 0;
  static const int _sFalse = 1;
  static const int _eNotImpl = -2147467263; // 0x80004001
  static const int _eNoInterface = -2147467262; // 0x80004002
  static const int _eFail = -2147467259; // 0x80004005
  static const int _dvEFormatEtc = -2147221404; // 0x80040064
  static const int _oleEAdviseNotSupported = -2147221501; // 0x80040003

  static const int _dragDropSDrop = 0x00040100;
  static const int _dragDropSCancel = 0x00040101;
  static const int _dragDropSUseDefaultCursors = 0x00040102;

  static const int _cfHdrop = 15;
  static const int _tymedHglobal = 1;
  static const int _dropEffectCopy = 1;
  static const int _gmemMoveable = 0x0002;
  static const int _mkLButton = 0x0001;
  static const int _mkRButton = 0x0002;
  static const int _dvAspectContent = 1;
  static const int _datadirGet = 1;
  static const int _mouseEventMove = 0x0001;

  // ------------------------------------------------------------ 绑定

  static _OleBindings? _cachedBindings;
  static bool _bindingsLoaded = false;
  static int _cachedPreferredFormat = 0;

  static _OleBindings? get _bindings {
    if (_bindingsLoaded) return _cachedBindings;
    _bindingsLoaded = true;
    _cachedBindings = _OleBindings.open();
    return _cachedBindings;
  }

  // ------------------------------------------------------------ 当前拖拽状态

  // 同一时刻只会有一次拖拽（主线程阻塞在 DoDragDrop 里），所以数据对象与
  // 枚举器需要的载荷状态用静态字段传递即可，COM 回调里直接读取。
  static int _activeHdrop = 0;
  static int _activePreferredHGlobal = 0;
  static int _activePreferredFormat = 0;

  /// 自动投放模式：拖拽循环一启动就返回 DROP（此时鼠标左键已松开）。
  ///
  /// 下载任务完成后由应用在记录下来的投放点自动补一次 OLE 投放，不需要用户
  /// 再拖一次；不设这个标记的话 `DoDragDrop` 会一直等用户松手。
  static bool _forceDrop = false;

  // ------------------------------------------------------------ 入口

  /// 把 [paths] 作为 `CF_HDROP` 拖出给系统。
  ///
  /// 阻塞直到用户投放或取消；返回结果带 HRESULT 便于调用方排查。
  ///
  /// [dropPoint] 不为空时表示「自动投放」：把光标移到该屏幕坐标（物理像素），
  /// 进入 `DoDragDrop` 后立刻投放到该位置下的窗口（桌面 / 资源管理器 / 第三方
  /// 文件管理器），结束后把光标移回原位。用于拖出下载完成后补投递。
  static WindowsFileDragResult startFiles(
    List<String> paths, {
    Offset? dropPoint,
  }) {
    final cleaned = [
      for (final path in paths)
        if (path.trim().isNotEmpty) path,
    ];
    if (cleaned.isEmpty) {
      return WindowsFileDragResult.failed('emptyPaths');
    }
    final bindings = _bindings;
    if (bindings == null) {
      return WindowsFileDragResult.failed('unsupported');
    }

    final oleHr = bindings.oleInitialize(nullptr);
    if (oleHr != _sOk && oleHr != _sFalse) {
      return WindowsFileDragResult(
        started: false,
        accepted: false,
        hr: oleHr,
        effect: 0,
        error: 'oleInitialize',
      );
    }

    final hDrop = _createDropFilesHGlobal(bindings, cleaned);
    if (hDrop == 0) {
      bindings.oleUninitialize();
      return WindowsFileDragResult.failed('createHdrop');
    }
    final preferredFormat = _preferredDropEffectFormat(bindings);
    final preferred = preferredFormat == 0
        ? 0
        : _createDwordHGlobal(bindings, _dropEffectCopy);

    _activeHdrop = hDrop;
    _activePreferredHGlobal = preferred;
    _activePreferredFormat = preferredFormat;

    var hr = _eFail;
    var effect = 0;
    final effectOut = calloc<Uint32>();
    Pointer<Void>? dataObject;
    Pointer<Void>? dropSource;
    int? savedCursorX;
    int? savedCursorY;
    try {
      dataObject = _createComObject(_ensureDataObjectVtable());
      dropSource = _createComObject(_ensureDropSourceVtable());
      if (dropPoint != null) {
        final saved = _moveCursorForDrop(bindings, dropPoint);
        savedCursorX = saved?.x;
        savedCursorY = saved?.y;
        _forceDrop = true;
      }
      hr = bindings.doDragDrop(
        dataObject,
        dropSource,
        _dropEffectCopy,
        effectOut,
      );
      effect = effectOut.value;
    } on Object catch (error) {
      return WindowsFileDragResult(
        started: false,
        accepted: false,
        hr: hr,
        effect: effect,
        error: '$error',
      );
    } finally {
      _forceDrop = false;
      if (savedCursorX != null && savedCursorY != null) {
        bindings.setCursorPos(savedCursorX, savedCursorY);
      }
      calloc.free(effectOut);
      if (dropSource != null) calloc.free(dropSource);
      if (dataObject != null) calloc.free(dataObject);
      _activeHdrop = 0;
      _activePreferredHGlobal = 0;
      _activePreferredFormat = 0;
      bindings.globalFree(hDrop);
      if (preferred != 0) bindings.globalFree(preferred);
      bindings.oleUninitialize();
    }

    final accepted = hr == _dragDropSDrop && (effect & _dropEffectCopy) != 0;
    final started =
        hr == _dragDropSDrop || hr == _dragDropSCancel || hr == _sOk;
    return WindowsFileDragResult(
      started: started,
      accepted: accepted,
      hr: hr,
      effect: effect,
    );
  }

  // ------------------------------------------------------------ HGLOBAL

  static int _preferredDropEffectFormat(_OleBindings bindings) {
    if (_cachedPreferredFormat != 0) return _cachedPreferredFormat;
    final name = 'Preferred DropEffect'.toNativeUtf16();
    try {
      _cachedPreferredFormat = bindings.registerClipboardFormat(name);
    } finally {
      calloc.free(name);
    }
    return _cachedPreferredFormat;
  }

  /// 构造 `CF_HDROP` 的 `DROPFILES` 载荷：20 字节头 + 若干段以 NUL 结尾的
  /// UTF-16 路径 + 末尾 NUL（双 NUL 结尾）。
  @visibleForTesting
  static Uint8List encodeDropFiles(List<String> paths) {
    final units = <int>[];
    for (final path in paths) {
      for (final unit in path.codeUnits) {
        units.add(unit);
      }
      units.add(0);
    }
    units.add(0);
    final bytes = Uint8List(20 + units.length * 2);
    final data = ByteData.sublistView(bytes);
    data.setUint32(0, 20, Endian.little); // pFiles：文件列表相对结构体开头的偏移
    data.setUint32(16, 1, Endian.little); // fWide：UTF-16 路径
    for (var i = 0; i < units.length; i++) {
      data.setUint16(20 + i * 2, units[i], Endian.little);
    }
    return bytes;
  }

  static int _createDropFilesHGlobal(
    _OleBindings bindings,
    List<String> paths,
  ) {
    final payload = encodeDropFiles(paths);
    final hGlobal = bindings.globalAlloc(_gmemMoveable, payload.length);
    if (hGlobal == 0) return 0;
    final ptr = bindings.globalLock(hGlobal);
    if (ptr == nullptr) {
      bindings.globalFree(hGlobal);
      return 0;
    }
    try {
      final destination = ptr.cast<Uint8>();
      for (var i = 0; i < payload.length; i++) {
        destination[i] = payload[i];
      }
    } finally {
      bindings.globalUnlock(hGlobal);
    }
    return hGlobal;
  }

  static int _createDwordHGlobal(_OleBindings bindings, int value) {
    final hGlobal = bindings.globalAlloc(_gmemMoveable, 4);
    if (hGlobal == 0) return 0;
    final ptr = bindings.globalLock(hGlobal);
    if (ptr == nullptr) {
      bindings.globalFree(hGlobal);
      return 0;
    }
    ptr.cast<Uint32>().value = value;
    bindings.globalUnlock(hGlobal);
    return hGlobal;
  }

  static int _duplicateHGlobal(_OleBindings bindings, int source) {
    final size = bindings.globalSize(source);
    if (size <= 0) return 0;
    final copy = bindings.globalAlloc(_gmemMoveable, size);
    if (copy == 0) return 0;
    final srcPtr = bindings.globalLock(source);
    final dstPtr = bindings.globalLock(copy);
    if (srcPtr == nullptr || dstPtr == nullptr) {
      if (srcPtr != nullptr) bindings.globalUnlock(source);
      if (dstPtr != nullptr) bindings.globalUnlock(copy);
      bindings.globalFree(copy);
      return 0;
    }
    bindings.rtlMoveMemory(dstPtr, srcPtr, size);
    bindings.globalUnlock(source);
    bindings.globalUnlock(copy);
    return copy;
  }

  // ------------------------------------------------------------ COM 对象

  static Pointer<Void> _createComObject(Pointer<UintPtr> vtable) {
    final obj = calloc<UintPtr>(2);
    obj[0] = vtable.address;
    obj[1] = 1;
    return obj.cast<Void>();
  }

  static Pointer<UintPtr> _ensureDataObjectVtable() {
    final existing = _dataObjectVtable;
    if (existing != null) return existing;
    final vtable = calloc<UintPtr>(12);
    vtable[0] = Pointer.fromFunction<_QueryInterfaceNative>(
      _dataQueryInterface,
      _eNoInterface,
    ).address;
    vtable[1] = Pointer.fromFunction<_AddRefNative>(_addRef, 0).address;
    vtable[2] = Pointer.fromFunction<_AddRefNative>(_release, 0).address;
    vtable[3] = Pointer.fromFunction<_GetDataNative>(
      _dataGetData,
      _dvEFormatEtc,
    ).address;
    vtable[4] = Pointer.fromFunction<_GetDataNative>(
      _dataNotImpl3,
      _eNotImpl,
    ).address;
    vtable[5] = Pointer.fromFunction<_QueryGetDataNative>(
      _dataQueryGetData,
      _dvEFormatEtc,
    ).address;
    vtable[6] = Pointer.fromFunction<_GetDataNative>(
      _dataNotImpl3,
      _eNotImpl,
    ).address;
    vtable[7] = Pointer.fromFunction<_SetDataNative>(
      _dataSetData,
      _eNotImpl,
    ).address;
    vtable[8] = Pointer.fromFunction<_EnumFormatEtcNative>(
      _dataEnumFormatEtc,
      _eFail,
    ).address;
    vtable[9] = Pointer.fromFunction<_DAdviseNative>(
      _dataDAdvise,
      _oleEAdviseNotSupported,
    ).address;
    vtable[10] = Pointer.fromFunction<_DUnadviseNative>(
      _dataDUnadvise,
      _eNotImpl,
    ).address;
    vtable[11] = Pointer.fromFunction<_EnumDAdviseNative>(
      _dataEnumDAdvise,
      _eNotImpl,
    ).address;
    _dataObjectVtable = vtable;
    return vtable;
  }

  static Pointer<UintPtr> _ensureDropSourceVtable() {
    final existing = _dropSourceVtable;
    if (existing != null) return existing;
    final vtable = calloc<UintPtr>(5);
    vtable[0] = Pointer.fromFunction<_QueryInterfaceNative>(
      _dropSourceQueryInterface,
      _eNoInterface,
    ).address;
    vtable[1] = Pointer.fromFunction<_AddRefNative>(_addRef, 0).address;
    vtable[2] = Pointer.fromFunction<_AddRefNative>(_release, 0).address;
    vtable[3] = Pointer.fromFunction<_QueryContinueDragNative>(
      _queryContinueDrag,
      0,
    ).address;
    vtable[4] = Pointer.fromFunction<_GiveFeedbackNative>(
      _giveFeedback,
      _dragDropSUseDefaultCursors,
    ).address;
    _dropSourceVtable = vtable;
    return vtable;
  }

  static Pointer<UintPtr> _ensureEnumVtable() {
    final existing = _enumVtable;
    if (existing != null) return existing;
    final vtable = calloc<UintPtr>(7);
    vtable[0] = Pointer.fromFunction<_QueryInterfaceNative>(
      _enumQueryInterface,
      _eNoInterface,
    ).address;
    vtable[1] = Pointer.fromFunction<_AddRefNative>(_addRef, 0).address;
    vtable[2] = Pointer.fromFunction<_AddRefNative>(_enumRelease, 0).address;
    vtable[3] = Pointer.fromFunction<_EnumNextNative>(
      _enumNext,
      _eFail,
    ).address;
    vtable[4] = Pointer.fromFunction<_EnumSkipNative>(
      _enumSkip,
      _eFail,
    ).address;
    vtable[5] = Pointer.fromFunction<_EnumResetNative>(
      _enumReset,
      _eFail,
    ).address;
    vtable[6] = Pointer.fromFunction<_EnumCloneNative>(
      _enumClone,
      _eFail,
    ).address;
    _enumVtable = vtable;
    return vtable;
  }

  static Pointer<UintPtr>? _dataObjectVtable;
  static Pointer<UintPtr>? _dropSourceVtable;
  static Pointer<UintPtr>? _enumVtable;

  // ------------------------------------------------------------ IUnknown

  static bool _isIid(Pointer<Uint8> riid, int data1) {
    if (riid.cast<Uint32>().value != data1) return false;
    if ((riid + 4).cast<Uint16>().value != 0) return false;
    if ((riid + 6).cast<Uint16>().value != 0) return false;
    const expected = [0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46];
    for (var i = 0; i < 8; i++) {
      if ((riid + 8 + i).value != expected[i]) return false;
    }
    return true;
  }

  static int _queryInterface(
    Pointer self,
    Pointer riid,
    Pointer ppv,
    bool Function(Pointer<Uint8>) matches,
  ) {
    if (ppv == nullptr) return _eNoInterface;
    if (matches(riid.cast<Uint8>())) {
      ppv.cast<Pointer>().value = self;
      _addRef(self);
      return _sOk;
    }
    ppv.cast<Pointer>().value = nullptr;
    return _eNoInterface;
  }

  static int _addRef(Pointer self) {
    final obj = self.cast<UintPtr>();
    final next = obj[1].toInt() + 1;
    obj[1] = next;
    return next;
  }

  static int _release(Pointer self) {
    final obj = self.cast<UintPtr>();
    final count = obj[1].toInt();
    final next = count > 0 ? count - 1 : 0;
    obj[1] = next;
    return next;
  }

  // ------------------------------------------------------------ IDataObject

  static int _dataQueryInterface(Pointer self, Pointer riid, Pointer ppv) =>
      _queryInterface(
        self,
        riid,
        ppv,
        (id) => _isIid(id, 0) || _isIid(id, 0x0000010e),
      );

  static int _dropSourceQueryInterface(
    Pointer self,
    Pointer riid,
    Pointer ppv,
  ) => _queryInterface(
    self,
    riid,
    ppv,
    (id) => _isIid(id, 0) || _isIid(id, 0x00000121),
  );

  static int _enumQueryInterface(Pointer self, Pointer riid, Pointer ppv) =>
      _queryInterface(
        self,
        riid,
        ppv,
        (id) => _isIid(id, 0) || _isIid(id, 0x00000103),
      );

  static int _dataNotImpl3(Pointer self, Pointer a, Pointer b) => _eNotImpl;

  static int _dataSetData(Pointer self, Pointer a, Pointer b, int release) =>
      _eNotImpl;

  static int _dataDAdvise(
    Pointer self,
    Pointer formatEtc,
    int adviseFlags,
    Pointer adviseSink,
    Pointer connection,
  ) => _oleEAdviseNotSupported;

  static int _dataDUnadvise(Pointer self, int connection) => _eNotImpl;

  static int _dataEnumDAdvise(Pointer self, Pointer enumAdvise) => _eNotImpl;

  /// 校验 FORMATETC 并返回可提供的格式号；不支持返回 -1。
  ///
  /// `cfFormat` 是 `WORD`（2 字节），后面紧跟 6 字节填充；必须按 `Uint16` 读，
  /// 不能按 `Uint32` 读，否则调用方没清零的填充字节会被误判成别的格式号。
  static int _supportedFormat(Pointer pFormatEtc) {
    if (pFormatEtc == nullptr) return -1;
    final cf = pFormatEtc.cast<Uint16>().value;
    final tymed = (pFormatEtc.cast<Uint8>() + 24).cast<Uint32>().value;
    if (tymed != 0 && (tymed & _tymedHglobal) == 0) return -1;
    if (cf == _cfHdrop && _activeHdrop != 0) return cf;
    if (_activePreferredFormat != 0 &&
        cf == _activePreferredFormat &&
        _activePreferredHGlobal != 0) {
      return cf;
    }
    return -1;
  }

  static int _dataQueryGetData(Pointer self, Pointer pFormatEtc) =>
      _supportedFormat(pFormatEtc) >= 0 ? _sOk : _dvEFormatEtc;

  static int _dataGetData(Pointer self, Pointer pFormatEtc, Pointer pMedium) {
    if (pMedium == nullptr) return _dvEFormatEtc;
    final format = _supportedFormat(pFormatEtc);
    if (format < 0) return _dvEFormatEtc;
    final bindings = _bindings;
    if (bindings == null) return _eFail;
    final source = format == _cfHdrop ? _activeHdrop : _activePreferredHGlobal;
    final copy = _duplicateHGlobal(bindings, source);
    if (copy == 0) return _eFail;
    final med = pMedium.cast<Uint8>();
    // STGMEDIUM 在 x64 上 24 字节：tymed(4)+填充(4)+hGlobal(8)+pUnkForRelease(8)。
    for (var i = 0; i < 24; i++) {
      med[i] = 0;
    }
    med.cast<Uint32>().value = _tymedHglobal;
    (med + 8).cast<IntPtr>().value = copy;
    (med + 16).cast<Pointer>().value = nullptr;
    return _sOk;
  }

  static int _dataEnumFormatEtc(Pointer self, int dwDirection, Pointer ppEnum) {
    if (ppEnum == nullptr) return _eFail;
    if (dwDirection != _datadirGet) return _eNotImpl;
    final obj = calloc<UintPtr>(3);
    obj[0] = _ensureEnumVtable().address;
    obj[1] = 1;
    obj[2] = 0;
    ppEnum.cast<Pointer>().value = obj.cast<Void>();
    return _sOk;
  }

  // ------------------------------------------------------------ IEnumFORMATETC

  static List<int> _enumFormats() => [
    _cfHdrop,
    if (_activePreferredFormat != 0) _activePreferredFormat,
  ];

  static int _enumRelease(Pointer self) {
    final obj = self.cast<UintPtr>();
    final count = obj[1].toInt();
    final next = count > 0 ? count - 1 : 0;
    obj[1] = next;
    if (next == 0) calloc.free(self.cast());
    return next;
  }

  static int _enumNext(
    Pointer self,
    int celt,
    Pointer rgelt,
    Pointer pceltFetched,
  ) {
    final obj = self.cast<UintPtr>();
    final formats = _enumFormats();
    var index = obj[2].toInt();
    var fetched = 0;
    final base = rgelt.cast<Uint8>();
    while (fetched < celt && index < formats.length) {
      // FORMATETC 在 x64 上 32 字节：cfFormat(2)+填充(6)+ptd(8)+
      // dwAspect(4)+lindex(4)+tymed(4)+填充(4)。
      final target = base + fetched * 32;
      for (var i = 0; i < 32; i++) {
        target[i] = 0;
      }
      target.cast<Uint16>().value = formats[index];
      (target + 16).cast<Uint32>().value = _dvAspectContent;
      (target + 20).cast<Int32>().value = -1;
      (target + 24).cast<Uint32>().value = _tymedHglobal;
      fetched++;
      index++;
    }
    obj[2] = index;
    if (pceltFetched != nullptr) {
      pceltFetched.cast<Uint32>().value = fetched;
    }
    return fetched == celt ? _sOk : _sFalse;
  }

  static int _enumSkip(Pointer self, int celt) {
    final obj = self.cast<UintPtr>();
    final total = _enumFormats().length;
    var index = obj[2].toInt() + celt;
    if (index > total) index = total;
    obj[2] = index;
    return index < total ? _sOk : _sFalse;
  }

  static int _enumReset(Pointer self) {
    self.cast<UintPtr>()[2] = 0;
    return _sOk;
  }

  static int _enumClone(Pointer self, Pointer ppEnum) {
    if (ppEnum == nullptr) return _eFail;
    final obj = calloc<UintPtr>(3);
    obj[0] = _ensureEnumVtable().address;
    obj[1] = 1;
    obj[2] = self.cast<UintPtr>()[2];
    ppEnum.cast<Pointer>().value = obj.cast<Void>();
    return _sOk;
  }

  // ------------------------------------------------------------ IDropSource

  static int _queryContinueDrag(Pointer self, int escapePressed, int keyState) {
    if (_forceDrop) return _dragDropSDrop;
    if (escapePressed != 0) return _dragDropSCancel;
    if ((keyState & _mkRButton) != 0) return _dragDropSCancel;
    if ((keyState & _mkLButton) == 0) return _dragDropSDrop;
    return _sOk;
  }

  /// 把光标移到投放点并制造一次 1px 鼠标移动（确保 OLE 拖拽循环收到输入事件
  /// 后立刻调用 `QueryContinueDrag`）；返回原光标位置用于恢复。
  static ({int x, int y})? _moveCursorForDrop(
    _OleBindings bindings,
    Offset point,
  ) {
    final previous = calloc<Int32>(2);
    try {
      if (bindings.getCursorPos(previous) == 0) return null;
      final x = point.dx.round();
      final y = point.dy.round();
      bindings.setCursorPos(x, y);
      bindings.mouseEvent(_mouseEventMove, 1, 0, 0, 0);
      bindings.mouseEvent(_mouseEventMove, -1, 0, 0, 0);
      bindings.setCursorPos(x, y);
      return (x: previous[0], y: previous[1]);
    } finally {
      calloc.free(previous);
    }
  }

  static int _giveFeedback(Pointer self, int effect) =>
      _dragDropSUseDefaultCursors;
}

// ------------------------------------------------------------ 原生签名

typedef _QueryInterfaceNative = Int32 Function(
  Pointer self,
  Pointer riid,
  Pointer ppv,
);
typedef _AddRefNative = Uint32 Function(Pointer self);
typedef _GetDataNative = Int32 Function(
  Pointer self,
  Pointer formatEtc,
  Pointer medium,
);
typedef _QueryGetDataNative = Int32 Function(Pointer self, Pointer formatEtc);
typedef _SetDataNative = Int32 Function(
  Pointer self,
  Pointer formatEtc,
  Pointer medium,
  Int32 f,
);
typedef _EnumFormatEtcNative = Int32 Function(
  Pointer self,
  Uint32 direction,
  Pointer ppEnum,
);
typedef _DAdviseNative = Int32 Function(
  Pointer self,
  Pointer formatEtc,
  Uint32 adviseFlags,
  Pointer adviseSink,
  Pointer connection,
);
typedef _DUnadviseNative = Int32 Function(Pointer self, Uint32 connection);
typedef _EnumDAdviseNative = Int32 Function(Pointer self, Pointer enumAdvise);
typedef _QueryContinueDragNative = Int32 Function(
  Pointer self,
  Int32 escapePressed,
  Uint32 keyState,
);
typedef _GiveFeedbackNative = Int32 Function(Pointer self, Uint32 effect);
typedef _EnumNextNative = Int32 Function(
  Pointer self,
  Uint32 celt,
  Pointer rgelt,
  Pointer pceltFetched,
);
typedef _EnumSkipNative = Int32 Function(Pointer self, Uint32 celt);
typedef _EnumResetNative = Int32 Function(Pointer self);
typedef _EnumCloneNative = Int32 Function(Pointer self, Pointer ppEnum);

typedef _OleInitializeNative = Int32 Function(Pointer reserved);
typedef _OleInitializeDart = int Function(Pointer reserved);
typedef _OleUninitializeNative = Void Function();
typedef _OleUninitializeDart = void Function();
typedef _DoDragDropNative = Int32 Function(
  Pointer dataObject,
  Pointer dropSource,
  Uint32 effects,
  Pointer<Uint32> effectOut,
);
typedef _DoDragDropDart = int Function(
  Pointer dataObject,
  Pointer dropSource,
  int effects,
  Pointer<Uint32> effectOut,
);
typedef _GlobalAllocNative = IntPtr Function(Uint32 flags, IntPtr bytes);
typedef _GlobalAllocDart = int Function(int flags, int bytes);
typedef _GlobalLockNative = Pointer<Void> Function(IntPtr handle);
typedef _GlobalLockDart = Pointer<Void> Function(int handle);
typedef _GlobalUnlockNative = Int32 Function(IntPtr handle);
typedef _GlobalUnlockDart = int Function(int handle);
typedef _GlobalFreeNative = IntPtr Function(IntPtr handle);
typedef _GlobalFreeDart = int Function(int handle);
typedef _GlobalSizeNative = IntPtr Function(IntPtr handle);
typedef _GlobalSizeDart = int Function(int handle);
typedef _RtlMoveMemoryNative = Void Function(
  Pointer destination,
  Pointer source,
  IntPtr length,
);
typedef _RtlMoveMemoryDart = void Function(
  Pointer destination,
  Pointer source,
  int length,
);
typedef _RegisterClipboardFormatNative = Uint32 Function(Pointer<Utf16> name);
typedef _RegisterClipboardFormatDart = int Function(Pointer<Utf16> name);
typedef _SetCursorPosNative = Int32 Function(Int32 x, Int32 y);
typedef _SetCursorPosDart = int Function(int x, int y);
typedef _GetCursorPosNative = Int32 Function(Pointer<Int32> point);
typedef _GetCursorPosDart = int Function(Pointer<Int32> point);
typedef _MouseEventNative = Void Function(
  Uint32 flags,
  Int32 dx,
  Int32 dy,
  Uint32 data,
  IntPtr extraInfo,
);
typedef _MouseEventDart = void Function(
  int flags,
  int dx,
  int dy,
  int data,
  int extraInfo,
);

class _OleBindings {
  _OleBindings._({
    required this.oleInitialize,
    required this.oleUninitialize,
    required this.doDragDrop,
    required this.globalAlloc,
    required this.globalLock,
    required this.globalUnlock,
    required this.globalFree,
    required this.globalSize,
    required this.rtlMoveMemory,
    required this.registerClipboardFormat,
    required this.setCursorPos,
    required this.getCursorPos,
    required this.mouseEvent,
  });

  final _OleInitializeDart oleInitialize;
  final _OleUninitializeDart oleUninitialize;
  final _DoDragDropDart doDragDrop;
  final _GlobalAllocDart globalAlloc;
  final _GlobalLockDart globalLock;
  final _GlobalUnlockDart globalUnlock;
  final _GlobalFreeDart globalFree;
  final _GlobalSizeDart globalSize;
  final _RtlMoveMemoryDart rtlMoveMemory;
  final _RegisterClipboardFormatDart registerClipboardFormat;
  final _SetCursorPosDart setCursorPos;
  final _GetCursorPosDart getCursorPos;
  final _MouseEventDart mouseEvent;

  static _OleBindings? open() {
    if (!Platform.isWindows) return null;
    try {
      final ole32 = DynamicLibrary.open('ole32.dll');
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final user32 = DynamicLibrary.open('user32.dll');
      return _OleBindings._(
        oleInitialize: ole32
            .lookupFunction<_OleInitializeNative, _OleInitializeDart>(
              'OleInitialize',
            ),
        oleUninitialize: ole32
            .lookupFunction<_OleUninitializeNative, _OleUninitializeDart>(
              'OleUninitialize',
            ),
        doDragDrop: ole32.lookupFunction<_DoDragDropNative, _DoDragDropDart>(
          'DoDragDrop',
        ),
        globalAlloc: kernel32
            .lookupFunction<_GlobalAllocNative, _GlobalAllocDart>(
              'GlobalAlloc',
            ),
        globalLock: kernel32.lookupFunction<_GlobalLockNative, _GlobalLockDart>(
          'GlobalLock',
        ),
        globalUnlock: kernel32
            .lookupFunction<_GlobalUnlockNative, _GlobalUnlockDart>(
              'GlobalUnlock',
            ),
        globalFree: kernel32.lookupFunction<_GlobalFreeNative, _GlobalFreeDart>(
          'GlobalFree',
        ),
        globalSize: kernel32.lookupFunction<_GlobalSizeNative, _GlobalSizeDart>(
          'GlobalSize',
        ),
        rtlMoveMemory: kernel32
            .lookupFunction<_RtlMoveMemoryNative, _RtlMoveMemoryDart>(
              'RtlMoveMemory',
            ),
        registerClipboardFormat: user32
            .lookupFunction<
              _RegisterClipboardFormatNative,
              _RegisterClipboardFormatDart
            >('RegisterClipboardFormatW'),
        setCursorPos: user32
            .lookupFunction<_SetCursorPosNative, _SetCursorPosDart>(
              'SetCursorPos',
            ),
        getCursorPos: user32
            .lookupFunction<_GetCursorPosNative, _GetCursorPosDart>(
              'GetCursorPos',
            ),
        mouseEvent: user32.lookupFunction<_MouseEventNative, _MouseEventDart>(
          'mouse_event',
        ),
      );
    } on Object {
      return null;
    }
  }
}
