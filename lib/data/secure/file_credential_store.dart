import 'dart:convert';
import 'dart:io';

import '../../core/app_paths.dart';
import '../../core/logging/app_logger.dart';
import '../../core/security/local_field_codec.dart';
import 'credential_store.dart';

/// 凭据存储：WebDAV 口令等敏感值落在 `AppData/config/credentials.json`。
///
/// 不用系统安全存储（`flutter_secure_storage`）：那套把文件写在系统
/// 「应用支持目录」，在用户看不见的地方散落文件，也带不走。这里跟
/// `remotes.json` 里的 `passwordSealed` 用同一套加密（[sealField]），
/// 整个 `AppData` 拷走就带着口令一起换机器。
class FileCredentialStore implements CredentialStore {
  FileCredentialStore({Future<String> Function()? path})
    : _path = path ?? (() => AppPaths.configFile(_fileName));

  static const _fileName = 'credentials.json';

  final Future<String> Function() _path;

  Map<String, String>? _secrets;

  /// 写文件串行化：并发保存两个远端时不能互相覆盖。
  Future<void> _queue = Future<void>.value();

  @override
  Future<void> write(String ref, String secret) {
    return _serialize(() async {
      final secrets = await _load();
      secrets[ref] = sealField(secret);
      await _flush(secrets);
    });
  }

  @override
  Future<String?> read(String ref) async {
    final secrets = await _load();
    final stored = secrets[ref];
    if (stored == null) return null;
    final plain = unsealField(stored);
    return plain.isEmpty ? null : plain;
  }

  @override
  Future<void> delete(String ref) {
    return _serialize(() async {
      final secrets = await _load();
      if (secrets.remove(ref) == null) return;
      await _flush(secrets);
    });
  }

  Future<Map<String, String>> _load() async {
    final cached = _secrets;
    if (cached != null) return cached;
    final secrets = <String, String>{};
    try {
      final file = File(await _path());
      if (await file.exists()) {
        final raw = jsonDecode(await file.readAsString());
        if (raw is Map) {
          final values = raw['secrets'];
          if (values is Map) {
            for (final entry in values.entries) {
              secrets[entry.key.toString()] = entry.value.toString();
            }
          }
        }
      }
    } on Object catch (error, stack) {
      // 文件损坏就当空库：宁可让用户重填一次口令，也别让设置页打不开。
      AppLogger.instance.exception(
        'security',
        'credentials.read.failed',
        error,
        stack,
      );
    }
    _secrets = secrets;
    return secrets;
  }

  Future<void> _flush(Map<String, String> secrets) async {
    final path = await _path();
    final file = File(path);
    final tmp = File('$path.tmp');
    await tmp.parent.create(recursive: true);
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ')
          .convert({'version': 1, 'secrets': secrets}),
      flush: true,
    );
    // 先写临时文件再改名：写到一半断电也不会留下半个 JSON。
    await tmp.rename(file.path);
  }

  Future<void> _serialize(Future<void> Function() action) {
    final next = _queue.then((_) => action());
    // 队列用于保证顺序，本身不该把异常带给后续写操作。
    _queue = next.catchError((Object _) {});
    return next;
  }
}
