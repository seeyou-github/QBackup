import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 凭据存储抽象；口令只写入系统安全存储，绝不落盘明文。
abstract class CredentialStore {
  Future<void> write(String ref, String secret);

  Future<String?> read(String ref);

  Future<void> delete(String ref);
}

class SecureCredentialStore implements CredentialStore {
  SecureCredentialStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(encryptedSharedPreferences: true),
          );

  static const _prefix = 'qbackup.credential.';

  final FlutterSecureStorage _storage;

  @override
  Future<void> write(String ref, String secret) =>
      _storage.write(key: '$_prefix$ref', value: secret);

  @override
  Future<String?> read(String ref) => _storage.read(key: '$_prefix$ref');

  @override
  Future<void> delete(String ref) => _storage.delete(key: '$_prefix$ref');
}
