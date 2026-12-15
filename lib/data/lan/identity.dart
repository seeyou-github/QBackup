import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../core/app_paths.dart';

/// 本机局域网身份：自签证书 + 私钥 + 证书 SHA-256 指纹。
///
/// 指纹是设备在局域网里的永久 ID：改名、换 IP、切 Wi-Fi 都不变。
/// 身份文件放在 `AppData/lan/`（**不在** `config/` 下，不参与备份还原）：
/// 重装/换机 = 新身份，其他设备需要重新选择这台设备。
class LanIdentity {
  const LanIdentity({
    required this.fingerprint,
    required this.certificatePem,
    required this.privateKeyPem,
  });

  final String fingerprint;
  final String certificatePem;
  final String privateKeyPem;

  String get shortFingerprint =>
      fingerprint.length <= 8 ? fingerprint : fingerprint.substring(0, 8);

  static Future<LanIdentity> loadOrCreate() async {
    final root = await AppPaths.root();
    final dir = Directory(p.join(root.path, 'lan'));
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, 'identity.json'));
    if (await file.exists()) {
      try {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) {
          final cert = decoded['certificatePem'] as String? ?? '';
          final key = decoded['privateKeyPem'] as String? ?? '';
          if (cert.contains('BEGIN CERTIFICATE') &&
              key.contains('PRIVATE KEY')) {
            return LanIdentity(
              fingerprint: fingerprintFromCertificatePem(cert),
              certificatePem: cert,
              privateKeyPem: key,
            );
          }
        }
      } on Object {
        // 损坏的身份文件：重新生成一份（指纹随之变化）。
      }
    }
    final generated = await Isolate.run(_generateIdentityPemMap);
    final cert = generated['certificatePem']!;
    final key = generated['privateKeyPem']!;
    final identity = LanIdentity(
      fingerprint: fingerprintFromCertificatePem(cert),
      certificatePem: cert,
      privateKeyPem: key,
    );
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode({
        'certificatePem': identity.certificatePem,
        'privateKeyPem': identity.privateKeyPem,
      }),
      flush: true,
    );
    try {
      if (await file.exists()) await file.delete();
    } on Object {
      // 删不掉旧文件时下面 rename 会报错，由上层处理。
    }
    await tmp.rename(file.path);
    return identity;
  }

  /// 证书解密后的 DER 字节做 SHA-256，base64url（不带 `=`）。
  static String fingerprintFromCertificateDer(List<int> der) =>
      base64Url.encode(sha256.convert(der).bytes).replaceAll('=', '');

  static String fingerprintFromCertificatePem(String pem) =>
      fingerprintFromCertificateDer(pemToDer(pem));

  static List<int> pemToDer(String pem) {
    final body = pem
        .split(RegExp(r'\r?\n'))
        .where((line) => !line.startsWith('-----'))
        .join()
        .trim();
    return base64.decode(body);
  }
}

/// 在后台 Isolate 里生成 RSA-2048 自签证书与 PKCS#8 私钥 PEM。
///
/// 首次启动只生成一次（1～3 秒），之后读盘复用。
Map<String, String> _generateIdentityPemMap() {
  final pair = CryptoUtils.generateRSAKeyPair(keySize: 2048);
  final privateKey = pair.privateKey as RSAPrivateKey;
  final publicKey = pair.publicKey as RSAPublicKey;
  final csr = X509Utils.generateRsaCsrPem(
    {'CN': 'Backup LAN Device', 'O': 'Backup'},
    privateKey,
    publicKey,
  );
  final random = Random.secure();
  var serial = BigInt.zero;
  for (var i = 0; i < 8; i++) {
    serial = (serial << 8) | BigInt.from(random.nextInt(256));
  }
  // 掩码是十六进制字面量，必须指定 radix；未指定会按十进制解析并抛 FormatException。
  serial = (serial & BigInt.parse('7fffffffffffffff', radix: 16)) | BigInt.one;
  final certificate = X509Utils.generateSelfSignedCertificate(
    privateKey,
    csr,
    3650,
    serialNumber: serial.toString(),
  );
  final keyPem = CryptoUtils.encodeRSAPrivateKeyToPem(privateKey);
  return {'certificatePem': certificate, 'privateKeyPem': keyPem};
}
