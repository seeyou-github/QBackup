/// 修改时间比较：精确到秒。
///
/// 同一个文件在磁盘、快照 JSON、WebDAV 属性里的 mtime 可能带不同的亚秒尾数
/// （NTFS 100ns、序列化丢精度、FAT/部分网络盘只到 2 秒）。按毫秒比较会把
/// 「同一次写入的两条记录」判成改动，于是每打开一次详情页都重压一遍。
///
/// 统一截到秒：秒变了才算变。这也是「文件大小与修改时间」这一档的判定基准。
bool modifiedAtSecond(DateTime? a, DateTime? b) {
  if (a == null || b == null) return false;
  return _seconds(a) != _seconds(b);
}

/// 两边都有时间、且秒级一致（任一侧缺失时返回 false，交给调用方降级判断）。
bool sameModifiedAtSecond(DateTime? a, DateTime? b) {
  if (a == null || b == null) return false;
  return _seconds(a) == _seconds(b);
}

int _seconds(DateTime value) => value.toUtc().millisecondsSinceEpoch ~/ 1000;
