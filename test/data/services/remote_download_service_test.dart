import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/services/remote_download_service.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/services/remote_service.dart';

import '../../support/fake_remote_service.dart';

const _remote = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(url: 'https://nas.example.com/dav/'),
);

/// 按路径记录下载请求的假服务。
class _DownloadService extends FakeRemoteService {
  _DownloadService({this.failing = const {}});

  final Set<String> failing;
  final List<String> downloads = [];

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    downloads.add(remotePath);
    final target = File(localPath);
    await target.parent.create(recursive: true);
    await target.writeAsString('x');
    return TransferHandle(
      remotePath: remotePath,
      localPath: localPath,
      done: failing.contains(remotePath)
          ? Future.error(
              const AppError(
                AppErrorCategory.network,
                code: 'webdav.downloadFailed',
              ),
            )
          : Future.value(),
    );
  }
}

/// 第一次下载抛指定错误、之后正常：验证「网络异常自动重试一次」。
class _FlakyDownloadService extends _DownloadService {
  _FlakyDownloadService(this.error);

  final AppError error;
  int calls = 0;

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    calls++;
    if (calls == 1) {
      return TransferHandle(
        remotePath: remotePath,
        localPath: localPath,
        done: Future<void>.delayed(Duration.zero, () => throw error),
      );
    }
    return super.download(cfg, remotePath, localPath, onProgress: onProgress);
  }
}

void main() {
  late Directory target;
  late _DownloadService service;

  setUp(() async {
    target = await Directory.systemTemp.createTemp('dl_run');
    service = _DownloadService();
    service.seed('r1', 'src', [
      const RemoteEntry(path: 'src/a.txt', isDirectory: false, size: 10),
      const RemoteEntry(path: 'src/sub', isDirectory: true),
    ]);
    service.seed('r1', 'src/sub', [
      const RemoteEntry(path: 'src/sub/b.txt', isDirectory: false, size: 20),
    ]);
  });

  tearDown(() => target.delete(recursive: true));

  RemoteDownloadService build({
    Set<String> failing = const {},
    bool Function()? isCancelled,
    bool Function()? isPausing,
  }) {
    service = _DownloadService(failing: failing);
    service.seed('r1', 'src', [
      const RemoteEntry(path: 'src/a.txt', isDirectory: false, size: 10),
      const RemoteEntry(path: 'src/sub', isDirectory: true),
    ]);
    service.seed('r1', 'src/sub', [
      const RemoteEntry(path: 'src/sub/b.txt', isDirectory: false, size: 20),
    ]);
    return RemoteDownloadService(
      service: service,
      remote: _remote,
      targetDir: target.path,
      isCancelled: isCancelled,
      isPausing: isPausing,
    );
  }

  test('plan 递归展开目录，保留远端相对结构', () async {
    final run = build();
    final items = await run.plan([
      const RemoteEntry(path: 'src', isDirectory: true),
    ]);

    expect(items.map((item) => item.entry.path), [
      'src/a.txt',
      'src/sub/b.txt',
    ]);
    expect(
      items.map((item) => item.localPath.split(Platform.pathSeparator).last),
      ['a.txt', 'b.txt'],
    );
    expect(items.fold<int>(0, (sum, item) => sum + item.size), 30);
  });

  test('run 把每个文件落到对应目录并回报进度', () async {
    final run = build();
    final items = await run.plan([
      const RemoteEntry(path: 'src', isDirectory: true),
    ]);
    final done = <String>[];

    final outcome = await run.run(
      items,
      onFile: (item, ok) => done.add('${item.entry.path}:$ok'),
    );

    expect(outcome.done, 2);
    expect(outcome.failed, 0);
    expect(outcome.bytes, 30);
    expect(done, ['src/a.txt:true', 'src/sub/b.txt:true']);
    expect(await File('${target.path}/src/sub/b.txt').readAsString(), 'x');
  });

  test('单个文件失败不中断整批，只汇报错误码', () async {
    final run = build(failing: {'src/a.txt'});
    final items = await run.plan([
      const RemoteEntry(path: 'src', isDirectory: true),
    ]);

    final outcome = await run.run(items);

    expect(outcome.done, 1);
    expect(outcome.failed, 1);
    expect(outcome.errorCode, 'webdav.downloadFailed');
  });

  test('取消后不再继续下载后面的文件', () async {
    var cancelled = false;
    final run = build(isCancelled: () => cancelled);
    final items = await run.plan([
      const RemoteEntry(path: 'src', isDirectory: true),
    ]);

    final outcome = await run.run(
      items,
      onFile: (item, ok) => cancelled = true,
    );

    expect(outcome.done, 1);
    expect(outcome.errorCode, 'run.cancelled');
    expect(service.downloads, ['src/a.txt']);
  });

  test('取消断连导致的网络错误算「已取消」，不记成失败', () async {
    var cancelled = false;
    final aborting = _AbortOnDownloadService(() => cancelled = true);
    aborting.seed('r1', 'src', [
      const RemoteEntry(path: 'src/a.txt', isDirectory: false, size: 10),
    ]);
    final run = RemoteDownloadService(
      service: aborting,
      remote: _remote,
      targetDir: target.path,
      isCancelled: () => cancelled,
    );
    final items = await run.plan([
      const RemoteEntry(path: 'src', isDirectory: true),
    ]);
    final reported = <String>[];

    final outcome = await run.run(
      items,
      onFile: (item, ok) => reported.add('${item.entry.path}:$ok'),
    );

    // 断开连接后当前文件必然抛网络错误；那是取消的副作用，不是下载失败。
    expect(outcome.failed, 0);
    expect(outcome.done, 0);
    expect(outcome.errorCode, 'run.cancelled');
    expect(reported, isEmpty);
    // 手动取消＝这次不要了：已经写了一半的 .partial 不能留在用户目录里。
    expect(
      await File(
        [target.path, 'src', 'a.txt.partial'].join(Platform.pathSeparator),
      ).exists(),
      isFalse,
    );
  });

  test('网络异常自动重试一次：第二次成功就不算失败', () async {
    const error = AppError(AppErrorCategory.network, code: 'webdav.network');
    final flaky = _FlakyDownloadService(error);
    flaky.seed('r1', 'src', [
      const RemoteEntry(path: 'src/a.txt', isDirectory: false, size: 10),
    ]);
    final run = RemoteDownloadService(
      service: flaky,
      remote: _remote,
      targetDir: target.path,
    );
    final items = await run.plan([
      const RemoteEntry(path: 'src', isDirectory: true),
    ]);

    final outcome = await run.run(items);

    expect(flaky.calls, 2);
    expect(outcome.done, 1);
    expect(outcome.failed, 0);
    expect(outcome.errorCode, isNull);
  });

  test('非网络错误不自动重试', () async {
    const error = AppError(AppErrorCategory.config, code: 'webdav.notFound');
    final flaky = _FlakyDownloadService(error);
    flaky.seed('r1', 'src', [
      const RemoteEntry(path: 'src/a.txt', isDirectory: false, size: 10),
    ]);
    final run = RemoteDownloadService(
      service: flaky,
      remote: _remote,
      targetDir: target.path,
    );
    final items = await run.plan([
      const RemoteEntry(path: 'src', isDirectory: true),
    ]);

    final outcome = await run.run(items);

    expect(flaky.calls, 1);
    expect(outcome.failed, 1);
    expect(outcome.errorCode, 'webdav.notFound');
  });

  test('暂停断连保留 .partial，继续时才能从断点续传', () async {
    var stopped = false;
    final aborting = _AbortOnDownloadService(() => stopped = true);
    aborting.seed('r1', 'src', [
      const RemoteEntry(path: 'src/a.txt', isDirectory: false, size: 10),
    ]);
    final run = RemoteDownloadService(
      service: aborting,
      remote: _remote,
      targetDir: target.path,
      isCancelled: () => stopped,
      isPausing: () => true,
    );
    final items = await run.plan([
      const RemoteEntry(path: 'src', isDirectory: true),
    ]);

    final outcome = await run.run(items);

    expect(outcome.errorCode, 'run.cancelled');
    // 暂停不是「不要了」：断点必须留给下次继续，RangeDownloader 才有得续。
    expect(
      await File(
        [target.path, 'src', 'a.txt.partial'].join(Platform.pathSeparator),
      ).exists(),
      isTrue,
    );
  });
  test('plan 把空目录也建到本地（文件夹拖到本地不丢空文件夹）', () async {
    final run = build();
    service.seed('r1', 'src', [
      const RemoteEntry(path: 'src/empty', isDirectory: true),
    ]);

    final items = await run.plan([
      const RemoteEntry(path: 'src/empty', isDirectory: true),
    ]);

    expect(items, isEmpty);
    expect(Directory('${target.path}/src/empty').existsSync(), isTrue);
  });
}

/// 下载一开始就把取消位置起来的假服务：模拟「点了取消 → 断连 → 正在下的
/// 文件抛网络错误」这条时序。
class _AbortOnDownloadService extends FakeRemoteService {
  _AbortOnDownloadService(this.onDownload);

  final void Function() onDownload;

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    onDownload();
    // 模拟「已经下了一半」：取消时这些字节必须跟着一起清掉，否则用户目录里
    // 会留一堆 .partial。
    await File('$localPath.partial').writeAsBytes([1, 2, 3]);
    // 不能直接塞 `Future.error(...)`：它在构造时就已经是失败态，而 `run()` 要
    // 先 `await handle.done` 才会监听，中间隔了 microtask 边界，Dart 会把它当成
    // 「未处理的异步错误」直接判测试失败。延迟一拍再抛，才是真实时序（连接先
    // 断开，正在下的那个文件随后报网络错误）。
    return TransferHandle(
      remotePath: remotePath,
      localPath: localPath,
      done: Future<void>.delayed(
        Duration.zero,
        () => throw const AppError(
          AppErrorCategory.network,
          code: 'webdav.download',
        ),
      ),
    );
  }
}
