import '../../domain/models/window_size.dart';
import '../config/json_file_store.dart';

/// `settings.json` 顶层 `window` 段的读写。
///
/// Windows runner 也读写这一段（启动时定初始尺寸，缩放 / 关闭结束时保存），
/// 所以 [JsonFileStore] 必须开启跨进程锁：两边都锁 `settings.json.lock`，
/// 不会拿旧快照互相覆盖。
class WindowSizeRepository {
  WindowSizeRepository(this._file);

  /// 整份文件视图（不是 `section`）：`window` 是顶层段。
  final JsonFileStore _file;

  Future<WindowSize?> load() async =>
      WindowSize.fromJson((await _file.read())['window']);

  Future<void> save(WindowSize size) => _file.update((data) {
    data['window'] = size.toJson();
  });

  /// 去掉记录，下次启动用 runner 的默认尺寸。
  Future<void> clear() => _file.update((data) => data.remove('window'));
}
