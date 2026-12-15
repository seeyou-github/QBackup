import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart';

/// 默认生成的配对码长度与字符集。
const int lanPairingCodeLength = 8;

/// 生成用的字符集：去掉容易看错的 `0/O/1/I`，共 32 个字符（8 位约 40 bit）。
const String lanPairingCodeAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

/// 自定义配对码最大长度（默认生成的仍是 8 位字母数字；用户可自由输入）。
const int lanPairingCodeMaxLength = 64;

/// 8 位字母数字码（弱码检测用）。
final RegExp _pairingCodePattern = RegExp(r'^[A-Z0-9]{8}$');

/// 把用户输入归一化成存储/比对形式：去掉空白与连字符并转大写。
///
/// 输入框允许 `abcd-efgh` 这种带分隔的写法；内部一律用大写。
String normalizePairingCode(String raw) =>
    raw.replaceAll(RegExp(r'[\s\-]+'), '').toUpperCase();

/// 是否是合法的配对码：归一化后非空且不超过 [lanPairingCodeMaxLength]。
///
/// 默认值仍是 8 位字母数字，但自定义时允许任意字符与长度（同一配对码在
/// 收发两端按相同规则归一化后参与密钥派生）。
bool isValidPairingCode(String raw) {
  final code = normalizePairingCode(raw);
  return code.isNotEmpty && code.length <= lanPairingCodeMaxLength;
}

/// 用安全随机数生成默认配对码。
String generatePairingCode([Random? random]) {
  final rng = random ?? Random.secure();
  final buffer = StringBuffer();
  for (var i = 0; i < lanPairingCodeLength; i++) {
    buffer.write(
      lanPairingCodeAlphabet[rng.nextInt(lanPairingCodeAlphabet.length)],
    );
  }
  return buffer.toString();
}

/// 展示形式：`XXXX-XXXX`。
String formatPairingCode(String code) {
  final normalized = normalizePairingCode(code);
  if (normalized.length != lanPairingCodeLength) return normalized;
  return '${normalized.substring(0, 4)}-${normalized.substring(4)}';
}

/// 明显偏弱的自定义码（只用于设置页提示，不阻止保存）。
bool isWeakPairingCode(String raw) {
  final code = normalizePairingCode(raw);
  if (!_pairingCodePattern.hasMatch(code)) return false;
  // 全部相同，或只有一两种字符。
  final unique = code.split('').toSet();
  if (unique.length <= 2) return true;
  // 连续递增/递减（12345678、87654321、ABCDEFGH）。
  var ascending = true;
  var descending = true;
  for (var i = 1; i < code.length; i++) {
    final prev = code.codeUnitAt(i - 1);
    final cur = code.codeUnitAt(i);
    if (cur != prev + 1) ascending = false;
    if (cur != prev - 1) descending = false;
  }
  if (ascending || descending) return true;
  // 2～4 位短串重复两遍及以上（ABABABAB、12341234）。
  for (var size = 1; size <= 4; size++) {
    if (code.length % size != 0) continue;
    final unit = code.substring(0, size);
    if (unit * (code.length ~/ size) == code) return true;
  }
  return false;
}

/// 由配对码派生双方共享密钥 K：PBKDF2-HMAC-SHA256，盐绑定接收端指纹。
///
/// 配对码本身永不上网：双方各自用本地保存的配对码算出同一个 K，再互发
/// HMAC 证明自己知道它。
Uint8List deriveLanPairingKey(
  String pairingCode,
  String receiverFingerprint, {
  int iterations = 50000,
}) {
  final normalized = normalizePairingCode(pairingCode);
  final salt = Uint8List.fromList(
    utf8.encode('qbackup-lan-v1|$receiverFingerprint'),
  );
  final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
    ..init(Pbkdf2Parameters(salt, iterations, 32));
  return derivator.process(Uint8List.fromList(utf8.encode(normalized)));
}

/// 异步版：在后台 isolate 里做 PBKDF2，避免首次配对/进入详情时阻塞界面。
///
/// 结果与 [deriveLanPairingKey] 完全一致；调用方可按 `(指纹, 配对码)` 缓存。
Future<Uint8List> deriveLanPairingKeyAsync(
  String pairingCode,
  String receiverFingerprint, {
  int iterations = 50000,
}) => Isolate.run(
  () => deriveLanPairingKey(
    pairingCode,
    receiverFingerprint,
    iterations: iterations,
  ),
);

/// 配对握手证明的角色标签与消息拼接（接收端/发送端各一条）。
const String lanPairRoleReceiver = 'pair-r';
const String lanPairRoleSender = 'pair-s';

String _pairProofBase64(
  List<int> key,
  String role,
  String receiverFingerprint,
  String senderFingerprint,
  String nonceS,
  String nonceR,
) {
  final message =
      '$role|$receiverFingerprint|$senderFingerprint|$nonceS|$nonceR';
  final digest = crypto.Hmac(crypto.sha256, key).convert(utf8.encode(message));
  return base64Url.encode(digest.bytes).replaceAll('=', '');
}

/// 接收端证明：`HMAC(K, "pair-r"|接收端指纹|发送端指纹|nonceS|nonceR)`。
String lanPairProofReceiver({
  required List<int> key,
  required String receiverFingerprint,
  required String senderFingerprint,
  required String nonceS,
  required String nonceR,
}) => _pairProofBase64(
  key,
  lanPairRoleReceiver,
  receiverFingerprint,
  senderFingerprint,
  nonceS,
  nonceR,
);

/// 发送端确认：`HMAC(K, "pair-s"|发送端指纹|接收端指纹|nonceS|nonceR)`。
///
/// 注意字段顺序与接收端证明相反（发送端在前），两条证明不能互相顶替。
String lanPairProofSender({
  required List<int> key,
  required String senderFingerprint,
  required String receiverFingerprint,
  required String nonceS,
  required String nonceR,
}) {
  final message =
      '$lanPairRoleSender|$senderFingerprint|$receiverFingerprint|$nonceS|$nonceR';
  final digest = crypto.Hmac(crypto.sha256, key).convert(utf8.encode(message));
  return base64Url.encode(digest.bytes).replaceAll('=', '');
}

/// 定长比较，避免按字符提前返回泄露时序信息。
bool constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

/// 随机 nonce / 会话令牌：256 bit 的 base64url 文本（不带 `=`）。
String randomLanToken({int bytes = 24}) {
  final rng = Random.secure();
  final data = Uint8List.fromList(
    List<int>.generate(bytes, (_) => rng.nextInt(256)),
  );
  return base64Url.encode(data).replaceAll('=', '');
}

/// 配对失败限速（按发送端指纹 + 全局连续失败两道闸）。
class LanPairingLimiter {
  LanPairingLimiter({
    DateTime Function()? clock,
    this.window = const Duration(seconds: 60),
    this.maxPerSender = 5,
    this.globalWindow = const Duration(minutes: 5),
    this.maxGlobal = 10,
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final Duration window;
  final int maxPerSender;
  final Duration globalWindow;
  final int maxGlobal;

  final Map<String, List<DateTime>> _senderFailures = {};
  final List<DateTime> _globalFailures = [];

  Duration? retryAfter(String senderFingerprint) {
    final now = _clock();
    final senderBlocked = _blockedUntil(
      _senderFailures[senderFingerprint],
      now,
      window,
      maxPerSender,
    );
    final globalBlocked = _blockedUntil(
      _globalFailures,
      now,
      globalWindow,
      maxGlobal,
    );
    final a = senderBlocked;
    final b = globalBlocked;
    if (a == null && b == null) return null;
    if (a == null) return b;
    if (b == null) return a;
    return a > b ? a : b;
  }

  Duration? _blockedUntil(
    List<DateTime>? failures,
    DateTime now,
    Duration span,
    int max,
  ) {
    // 未失败过的来源不是锁定对象，也不能对空/只读列表做 removeWhere。
    if (failures == null || failures.isEmpty) return null;
    failures.removeWhere((time) => now.difference(time) >= span);
    if (failures.length < max) return null;
    final oldest = failures.first;
    final remaining = span - now.difference(oldest);
    return remaining.isNegative ? Duration.zero : remaining;
  }

  void recordFailure(String senderFingerprint) {
    final now = _clock();
    _senderFailures.putIfAbsent(senderFingerprint, () => []).add(now);
    _globalFailures.add(now);
  }

  void recordSuccess(String senderFingerprint) {
    _senderFailures.remove(senderFingerprint);
    _globalFailures.clear();
  }

  void reset() {
    _senderFailures.clear();
    _globalFailures.clear();
  }
}
