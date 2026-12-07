/// 凭据存储抽象：口令只以密封后的形式落盘，绝不出现明文。
///
/// 实现见 `file_credential_store.dart`（`AppData/config/credentials.json`）。
abstract class CredentialStore {
  Future<void> write(String ref, String secret);

  Future<String?> read(String ref);

  Future<void> delete(String ref);
}
