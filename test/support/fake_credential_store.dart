import 'package:qbackup/data/secure/credential_store.dart';

class InMemoryCredentialStore implements CredentialStore {
  final Map<String, String> secrets = {};

  @override
  Future<void> write(String ref, String secret) async {
    secrets[ref] = secret;
  }

  @override
  Future<String?> read(String ref) async => secrets[ref];

  @override
  Future<void> delete(String ref) async {
    secrets.remove(ref);
  }
}
