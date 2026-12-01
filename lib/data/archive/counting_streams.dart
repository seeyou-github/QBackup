import 'dart:typed_data';

import 'package:archive/archive.dart';

/// 只读的计数包装：把底层 [InputStream] 的每一次真实读取折算成字节数上报。
///
/// 计数口径是「读位置的净前进量」，因此即使编码器回退读位置也不会重复累计。
/// `archive` 的编码器主要走 [readInto]，个别路径走 [readBytes] / [readByte]，
/// 三者都要覆盖，否则进度会跳变。
class CountingInputStream extends InputStream {
  CountingInputStream(this._inner, {required this.onBytes})
    : _maxPosition = _inner.position,
      super(byteOrder: _inner.byteOrder);

  final InputStream _inner;

  /// 已上报过的最高读位置：只有「读到新位置」才算新字节，
  /// 回退后重读同一段不会重复计入进度。
  int _maxPosition;

  /// 每读到一段新字节就回调一次（参数为本次增量，不是累计值）。
  final void Function(int bytes) onBytes;

  T _tracked<T>(T Function() read) {
    final before = _inner.position;
    final result = read();
    final after = _inner.position;
    if (after > before) {
      final baseline = before > _maxPosition ? before : _maxPosition;
      final delta = after - baseline;
      if (delta > 0) {
        _maxPosition = after;
        onBytes(delta);
      }
    }
    return result;
  }

  @override
  ByteOrder get byteOrder => _inner.byteOrder;

  @override
  set byteOrder(ByteOrder value) => _inner.byteOrder = value;

  @override
  int get position => _inner.position;

  @override
  set position(int value) => _inner.position = value;

  @override
  int get length => _inner.length;

  @override
  int get totalLength => _inner.totalLength;

  @override
  bool get isEOS => _inner.isEOS;

  @override
  bool open() => _inner.open();

  @override
  Future<void> close() => _inner.close();

  @override
  void closeSync() => _inner.closeSync();

  @override
  void reset() => _inner.reset();

  @override
  void setPosition(int v) => _inner.setPosition(v);

  @override
  void rewind([int length = 1]) => _inner.rewind(length);

  @override
  void skip(int length) => _inner.skip(length);

  @override
  InputStream subset({int? position, int? length, int? bufferSize}) =>
      _inner.subset(position: position, length: length, bufferSize: bufferSize);

  @override
  int readByte() => _tracked(_inner.readByte);

  @override
  int readInto(Uint8List into, int at, int count) =>
      _tracked(() => _inner.readInto(into, at, count));

  @override
  InputStream readBytes(int count) => _tracked(() => _inner.readBytes(count));

  @override
  Uint8List? viewBytes(int count) => _inner.viewBytes(count);

  @override
  Uint8List toUint8List() => _tracked(_inner.toUint8List);
}

/// 只计数、不落盘的输出流：用于「全量解码校验」时丢弃解压结果。
class NullOutputStream extends OutputStream {
  NullOutputStream() : super(byteOrder: ByteOrder.littleEndian);

  int _length = 0;

  @override
  int get length => _length;

  @override
  void clear() => _length = 0;

  @override
  void flush() {}

  @override
  void writeByte(int value) => _length += 1;

  @override
  void writeBytes(List<int> bytes, {int? length}) =>
      _length += length ?? bytes.length;

  @override
  void writeStream(InputStream stream) {
    final buffer = Uint8List(1 << 16);
    while (!stream.isEOS) {
      final got = stream.readInto(buffer, 0, buffer.length);
      if (got <= 0) break;
      _length += got;
    }
  }

  @override
  Uint8List subset(int start, [int? end]) => Uint8List(0);
}
