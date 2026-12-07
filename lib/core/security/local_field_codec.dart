/// 配置里少量敏感字段的本地编码工具（思路同 MintMusic 的 `local_field_codec`）。
///
/// **只是初级防护**：让数据库、导出包里不出现能直接读出来的明文口令，不作为
/// 真正的安全边界——密钥就在二进制里。换来的是「配置能跟着备份包换机器」：
/// 口令随远端配置（`config/settings.json` 的 `remotes` 段）一起走，还原后不用重填。
///
/// 为什么不用系统安全存储（`flutter_secure_storage`）：那套是**按机器**加密的
/// （Windows 走 DPAPI），拷到另一台机器就解不开，备份包也就永远带不走口令。
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

/// 编码结果前缀：用来区分「已密封」和「历史遗留的明文/空值」。
const _tag = 'qb1:';

/// 密钥片段：逐位掩码存放，源码与可执行文件里都不出现密钥原文。
const _fragments = <int>[
  0x3A, 0x9C, 0x5E, 0x11, 0x77, 0xD2, 0x48, 0xB4, //
  0x2F, 0xE3, 0x60, 0x1B, 0x8D, 0xC5,
];

/// AES 初始向量长度。
const _ivBytes = 16;

Uint8List? _keyCache;

/// 实际密钥 = SHA-256(掩码还原后的口令串)，32 字节，够 AES-256。
Uint8List get _key {
  final cached = _keyCache;
  if (cached != null) return cached;
  final text = String.fromCharCodes([
    for (var i = 0; i < _fragments.length; i++)
      _fragments[i] ^ ((0x1D + i * 29) & 0xFF),
  ]);
  final key = Uint8List.fromList(sha256.convert(utf8.encode(text)).bytes);
  _keyCache = key;
  return key;
}

PaddedBlockCipherImpl _cipher(
  Uint8List iv,
  Uint8List key, {
  required bool forEncrypt,
}) {
  final cipher = PaddedBlockCipherImpl(
    PKCS7Padding(),
    CBCBlockCipher(AESEngine()),
  );
  cipher.init(
    forEncrypt,
    PaddedBlockCipherParameters<CipherParameters, CipherParameters>(
      ParametersWithIV(KeyParameter(key), iv),
      null,
    ),
  );
  return cipher;
}

/// 把明文密封成可以写进配置/备份包的文本；空值仍然是空串。
///
/// 每次都用新的随机 IV，同样的明文得到不同密文——所以**只在写入时密封一次**，
/// 读出来原样保存；不要每次序列化都重算，否则包内容会随机变化，自动备份的
/// 「内容没变就不重复上传」就失效了。
String sealField(String plain) {
  if (plain.isEmpty) return '';
  final iv = Uint8List.fromList(
    List<int>.generate(_ivBytes, (_) => Random.secure().nextInt(256)),
  );
  final body = _cipher(
    iv,
    _key,
    forEncrypt: true,
  ).process(Uint8List.fromList(utf8.encode(plain)));
  final out = Uint8List(_ivBytes + body.length)
    ..setRange(0, _ivBytes, iv)
    ..setRange(_ivBytes, _ivBytes + body.length, body);
  return '$_tag${base64Url.encode(out)}';
}

/// 还原 [sealField] 的结果。
///
/// 不带本工具前缀的值（历史明文、空串）原样返回；内容损坏时返回空串，
/// 避免一条坏字段让整份配置读不出来。
String unsealField(String stored) {
  if (!stored.startsWith(_tag)) return stored;
  try {
    final bytes = base64Url.decode(stored.substring(_tag.length));
    if (bytes.length <= _ivBytes) return '';
    final iv = Uint8List.sublistView(bytes, 0, _ivBytes);
    final body = Uint8List.sublistView(bytes, _ivBytes);
    return utf8.decode(_cipher(iv, _key, forEncrypt: false).process(body));
  } on Object {
    return '';
  }
}
