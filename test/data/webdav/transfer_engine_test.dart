import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/core/errors/app_error.dart';
import 'package:qbackup/data/webdav/transfer_engine.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/models/remote.dart';
import 'package:qbackup/domain/models/remote_capabilities.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/remote_entry.dart';
import 'package:qbackup/domain/planning/diff_planner.dart';
import 'package:qbackup/domain/retry/retry_policy.dart';
import 'package:qbackup/domain/services/remote_service.dart';

class EngineService implements RemoteService {
  final List<String> uploads = [];
  final List<String> downloads = [];
  final Map<String, Object> uploadErrors = {};
  AppError? listError;

  /// 打开后上传会像真实实现一样逐块回报累计字节。
  bool reportProgress = false;

  /// 上传刚发起时触发，用来模拟「传输中途用户点了暂停」。
  void Function(String path)? onUploadStart;

  @override
  Future<RemoteCapabilities> capabilities(RemoteConfig cfg) async =>
      RemoteCapabilities.unknown;

  @override
  Future<List<RemoteEntry>> list(RemoteConfig cfg, String path) async =>
      const [];

  @override
  Future<void> mkdir(RemoteConfig cfg, String path) async {}

  @override
  Future<TransferHandle> upload(
    RemoteConfig cfg,
    String localPath,
    String remotePath, {
    void Function(int doneBytes)? onProgress,
    void Function(List<int> chunk)? onSourceChunk,
    void Function()? onSourceRestart,
  }) async {
    onUploadStart?.call(remotePath);
    final error = uploadErrors.remove(remotePath);
    if (error != null) throw error;
    uploads.add(remotePath);
    if (reportProgress) {
      onProgress?.call(2);
      onProgress?.call(4);
    }
    return TransferHandle(
      remotePath: remotePath,
      localPath: localPath,
      done: Future.value(),
    );
  }

  @override
  Future<TransferHandle> download(
    RemoteConfig cfg,
    String remotePath,
    String localPath, {
    void Function(int doneBytes)? onProgress,
  }) async {
    downloads.add(remotePath);
    return TransferHandle(
      remotePath: remotePath,
      localPath: localPath,
      done: Future.value(),
    );
  }
}

const cfg = RemoteConfig(
  id: 'r1',
  name: 'NAS',
  kind: RemoteKind.webdav,
  webdav: WebDavRemoteConfig(url: 'https://nas.example.com/dav/'),
);

TransferOp uploadOp(String path, {int size = 4}) => TransferOp(
  type: TransferOpType.upload,
  path: path,
  source: FsEntry(path: path, isDirectory: false, size: size),
);

DiffPlan planOf(List<TransferOp> operations) => DiffPlan(
  operations: operations,
  added: 0,
  modified: 0,
  unchanged: 0,
  extras: 0,
  deleteLimitExceeded: false,
);

TransferEngine engine(
  EngineService service, {
  int concurrency = 2,
  RemoteDelete? delete,
  Set<String> skipPaths = const {},
  void Function(TransferOp op, String? digest)? onFileDone,
  void Function(TransferOp op, AppError error)? onFileFailed,
  void Function(TransferOp op)? onDeleteDone,
  void Function(TransferOp op, int doneBytes)? onBytes,
  bool Function()? isCancelled,
}) => TransferEngine(
  service: service,
  remote: cfg,
  localRoot: '/local/root',
  remoteRoot: 'backup',
  delete: delete,
  concurrency: concurrency,
  retry: RetryPolicy(sleep: (_) async {}, jitter: () => 1),
  skipPaths: skipPaths,
  onFileDone: onFileDone,
  onFileFailed: onFileFailed,
  onDeleteDone: onDeleteDone,
  onBytes: onBytes,
  isCancelled: isCancelled,
);

void main() {
  test('并发上传全部成功并回报路径', () async {
    final service = EngineService();
    final done = <String>[];
    final result = await engine(
      service,
      onFileDone: (op, _) => done.add(op.path),
    ).run(planOf([uploadOp('a.txt'), uploadOp('b.txt'), uploadOp('c.txt')]));

    expect(result.succeeded, 3);
    expect(result.hasFailures, isFalse);
    expect(result.skipped, 0);
    expect(done, hasLength(3));
    expect(service.uploads.toSet(), {
      'backup/a.txt',
      'backup/b.txt',
      'backup/c.txt',
    });
  });

  test('上传途中的累计字节会转发给 onBytes', () async {
    final service = EngineService()..reportProgress = true;
    final seen = <int>[];
    await engine(
      service,
      onBytes: (op, done) => seen.add(done),
    ).run(planOf([uploadOp('a.txt', size: 4)]));

    // 引擎不加工字节数，原样透传（由上层做绝对值收口）。
    expect(seen, [2, 4]);
  });

  test('skipPaths 跳过已完成文件', () async {
    final service = EngineService();
    final result = await engine(
      service,
      skipPaths: {'a.txt'},
    ).run(planOf([uploadOp('a.txt'), uploadOp('b.txt')]));

    expect(result.skipped, 1);
    expect(result.succeeded, 1);
    expect(service.uploads, ['backup/b.txt']);
  });

  test('网络错误按策略重试后成功', () async {
    final service = EngineService()
      ..uploadErrors['backup/a.txt'] = const AppError(
        AppErrorCategory.network,
        code: 'net.reset',
      );
    final result = await engine(service).run(planOf([uploadOp('a.txt')]));

    expect(result.succeeded, 1);
    expect(result.hasFailures, isFalse);
    expect(service.uploads, ['backup/a.txt']);
  });

  test('暂停中途断连的裸错误按 cancelled 收尾，不记失败文件', () async {
    var cancelled = false;
    final service = EngineService()
      ..onUploadStart = (_) {
        cancelled = true;
      }
      ..uploadErrors['backup/a.txt'] = StateError(
        'Bad state: Client is closed',
      );
    final failed = <String>[];

    await expectLater(
      engine(
        service,
        concurrency: 1,
        isCancelled: () => cancelled,
        onFileFailed: (op, _) => failed.add(op.path),
      ).run(planOf([uploadOp('a.txt'), uploadOp('b.txt')])),
      throwsA(
        isA<AppError>().having(
          (error) => error.category,
          'category',
          AppErrorCategory.cancelled,
        ),
      ),
    );
    expect(failed, isEmpty);
    expect(service.uploads, isEmpty);
  });

  test('auth 错误致命：中止队列并抛出', () async {
    final service = EngineService()
      ..uploadErrors['backup/a.txt'] = const AppError(
        AppErrorCategory.auth,
        code: 'auth.invalid',
      );
    final failed = <String>[];
    await expectLater(
      engine(
        service,
        concurrency: 1,
        onFileFailed: (op, _) => failed.add(op.path),
      ).run(planOf([uploadOp('a.txt'), uploadOp('b.txt')])),
      throwsA(
        isA<AppError>().having(
          (error) => error.category,
          'category',
          AppErrorCategory.auth,
        ),
      ),
    );
    expect(failed, ['a.txt']);
    expect(service.uploads, isEmpty);
  });

  test('先传输后删除，删除回调在传输完成后执行', () async {
    final service = EngineService();
    final order = <String>[];
    final result =
        await engine(
          service,
          delete: (cfg, path) async => order.add(path),
          onDeleteDone: (op) => order.add('done:${op.path}'),
        ).run(
          planOf([
            TransferOp(type: TransferOpType.deleteRemote, path: 'old.txt'),
            uploadOp('a.txt'),
          ]),
        );

    expect(result.succeeded, 1);
    expect(result.deleted, 1);
    expect(order, ['backup/old.txt', 'done:old.txt']);
    expect(service.uploads, ['backup/a.txt']);
  });

  test('缺少删除回调时报 config 错误', () async {
    final service = EngineService();
    await expectLater(
      engine(service).run(
        planOf([TransferOp(type: TransferOpType.deleteRemote, path: 'x.txt')]),
      ),
      throwsA(
        isA<AppError>().having(
          (error) => error.code,
          'code',
          'run.deleteUnsupported',
        ),
      ),
    );
  });

  test('deleteLocal 删除磁盘文件并计数', () async {
    final dir = await Directory.systemTemp.createTemp('engine_delete');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/gone.txt');
    await file.writeAsString('x');

    final result =
        await TransferEngine(
          service: EngineService(),
          remote: cfg,
          localRoot: dir.path,
          remoteRoot: '',
          retry: RetryPolicy(sleep: (_) async {}),
        ).run(
          planOf([
            TransferOp(type: TransferOpType.deleteLocal, path: 'gone.txt'),
          ]),
        );

    expect(result.deleted, 1);
    expect(await file.exists(), isFalse);
  });

  test('deleteLocal 目录时整棵子树一起删', () async {
    final dir = await Directory.systemTemp.createTemp('engine_rmdir');
    addTearDown(() => dir.delete(recursive: true));
    final nested = Directory('${dir.path}/Test-src/sub');
    await nested.create(recursive: true);
    await File('${nested.path}/a.txt').writeAsString('x');

    final result =
        await TransferEngine(
          service: EngineService(),
          remote: cfg,
          localRoot: dir.path,
          remoteRoot: '',
          retry: RetryPolicy(sleep: (_) async {}),
        ).run(
          planOf([
            TransferOp(
              type: TransferOpType.deleteLocal,
              path: 'Test-src',
              isDir: true,
            ),
          ]),
        );

    expect(result.deleted, 1);
    expect(await Directory('${dir.path}/Test-src').exists(), isFalse);
  });

  test('deleteRemote 目录同样交给删除回调（WebDAV 递归删）', () async {
    final deleted = <String>[];
    await engine(
      EngineService(),
      delete: (cfg, path) async => deleted.add(path),
    ).run(
      planOf([
        TransferOp(
          type: TransferOpType.deleteRemote,
          path: 'Test-src',
          isDir: true,
        ),
      ]),
    );

    expect(deleted, ['backup/Test-src']);
  });

  test('下载使用远端根与本地根的拼接', () async {
    final service = EngineService();
    await engine(service).run(
      planOf([
        TransferOp(
          type: TransferOpType.download,
          path: 'sub/x.bin',
          source: FsEntry(path: 'sub/x.bin', isDirectory: false, size: 1),
        ),
      ]),
    );
    expect(service.downloads, ['backup/sub/x.bin']);
  });

  test('取消在文件间生效', () async {
    final service = EngineService();
    var calls = 0;
    await expectLater(
      engine(
        service,
        concurrency: 1,
        onFileDone: (_, _) => calls++,
        isCancelled: () => calls > 0,
      ).run(planOf([uploadOp('a.txt'), uploadOp('b.txt')])),
      throwsA(
        isA<AppError>().having(
          (error) => error.category,
          'category',
          AppErrorCategory.cancelled,
        ),
      ),
    );
    expect(service.uploads, ['backup/a.txt']);
  });

  test('上传成功但整文件回退读不出来：不记失败、不中断运行', () async {
    final service = EngineService();
    // 假服务不喂 onSourceChunk，本地根下也没有这个文件：整文件回退一定读不
    // 出来。传输已经成功，这里绝不能反过来把文件判失败——那会让整次运行报错、
    // 快照也不写，下次全量重传。
    final result = await engine(service).run(planOf([uploadOp('a.txt')]));

    expect(result.succeeded, 1);
    expect(result.hasFailures, isFalse);
    expect(result.digests, isEmpty);
    expect(service.uploads, ['backup/a.txt']);
  });

  test('空文件走管道摘要，不落整文件回退', () async {
    final dir = await Directory.systemTemp.createTemp('engine_empty');
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/empty.txt').create();

    final result = await TransferEngine(
      service: EngineService(),
      remote: cfg,
      localRoot: dir.path,
      remoteRoot: 'backup',
      retry: RetryPolicy(sleep: (_) async {}),
    ).run(planOf([uploadOp('empty.txt', size: 0)]));

    expect(result.succeeded, 1);
    expect(result.hasFailures, isFalse);
    // 空内容的 MD5；整文件回退读空流拿不到摘要，会直接抛 StateError。
    expect(result.digests['empty.txt'], 'd41d8cd98f00b204e9800998ecf8427e');
  });
}
