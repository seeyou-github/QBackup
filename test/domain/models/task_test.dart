import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/remote_config.dart';
import 'package:qbackup/domain/models/sync_direction.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';

Task makeTask({
  String id = 't1',
  String name = '照片备份',
  String description = '',
  SyncDirection direction = SyncDirection.localToRemoteSync,
  TransferMode mode = TransferMode.direct,
  ChecksumPolicy checksum = ChecksumPolicy.size,
  LocalRoot local = const LocalRoot.path('D:/Data'),
  CompressConfig? compress,
  RemoteTarget remote = const WebDavTarget(remoteId: 'r1', path: 'backup'),
  bool deleteGuardEnabled = true,
  int maxDelete = 500,
  Duration modifyWindow = const Duration(seconds: 1),
  double sortOrder = 0,
}) => Task(
  id: id,
  name: name,
  description: description,
  direction: direction,
  mode: mode,
  checksum: checksum,
  local: local,
  compress: compress,
  remote: remote,
  deleteGuardEnabled: deleteGuardEnabled,
  maxDelete: maxDelete,
  modifyWindow: modifyWindow,
  sortOrder: sortOrder,
  createdAt: DateTime.utc(2026, 1, 1, 8),
  updatedAt: DateTime.utc(2026, 1, 2, 9, 30),
);

void main() {
  group('Task.validate', () {
    test('default task is valid', () {
      expect(makeTask().validate(), isEmpty);
    });

    test('requires id and name', () {
      expect(makeTask(id: ' ').validate(), contains('task.id.empty'));
      expect(makeTask(name: '').validate(), contains('task.name.empty'));
    });

    test('enforces name and description length', () {
      expect(
        makeTask(name: 'a' * 41).validate(),
        contains('task.name.tooLong'),
      );
      expect(makeTask(name: '名' * 40).validate(), isEmpty);
      expect(
        makeTask(description: 'a' * 201).validate(),
        contains('task.description.tooLong'),
      );
    });

    test('requires local path', () {
      expect(
        makeTask(local: const LocalRoot.path(' ')).validate(),
        contains('task.local.empty'),
      );
    });

    test('rejects invalid remote path', () {
      final errors = makeTask(
        remote: const LanTarget(deviceId: 'd1', path: 'a/../b'),
      ).validate();
      expect(errors.any((e) => e.startsWith('task.remote.invalid')), isTrue);
    });

    test('local device target requires an absolute path', () {
      expect(
        makeTask(remote: const LocalTarget(path: 'D:/Backup/Photos'))
            .validate(),
        isEmpty,
      );
      expect(
        makeTask(remote: const LocalTarget(path: '/storage/emulated/0/B'))
            .validate(),
        isEmpty,
      );
      expect(
        makeTask(remote: const LocalTarget(path: 'photos'))
            .validate()
            .any((error) => error.startsWith('task.remote.invalid')),
        isTrue,
      );
      expect(
        makeTask(remote: const LocalTarget(path: ''))
            .validate()
            .any((error) => error.startsWith('task.remote.invalid')),
        isTrue,
      );
    });

    test('compress mode requires config and local-to-remote', () {
      expect(
        makeTask(mode: TransferMode.compress).validate(),
        contains('task.compress.missing'),
      );

      final errors = makeTask(
        mode: TransferMode.compress,
        direction: SyncDirection.remoteToLocalSync,
      ).validate();
      expect(errors, contains('task.compress.remoteToLocal'));
      expect(errors, contains('task.compress.missing'));
    });

    test('compress output must not overlap local root', () {
      const compress = CompressConfig(
        outputPath: 'D:/Data/out',
        roots: [RootSelection(relPath: 'photos')],
      );
      expect(
        makeTask(mode: TransferMode.compress, compress: compress).validate(),
        contains('task.compress.outputOverlapsLocal'),
      );

      const parentOutput = CompressConfig(
        outputPath: 'D:',
        roots: [RootSelection(relPath: 'photos')],
      );
      expect(
        makeTask(
          mode: TransferMode.compress,
          compress: parentOutput,
        ).validate(),
        contains('task.compress.outputOverlapsLocal'),
      );
    });

    test('surfaces compress validation errors', () {
      const compress = CompressConfig(
        outputPath: 'D:/Out',
        roots: [RootSelection(relPath: 'a/../b')],
      );
      final errors = makeTask(
        mode: TransferMode.compress,
        compress: compress,
      ).validate();
      expect(errors.any((e) => e.startsWith('compress.root.invalid')), isTrue);
    });

    test('checks numeric ranges', () {
      expect(
        makeTask(maxDelete: -1).validate(),
        contains('task.maxDelete.range'),
      );
      expect(
        makeTask(modifyWindow: const Duration(seconds: -1)).validate(),
        contains('task.modifyWindow.negative'),
      );
      expect(
        makeTask(sortOrder: double.nan).validate(),
        contains('task.sortOrder.nan'),
      );
    });
  });

  group('Task JSON', () {
    test('round-trips direct task', () {
      final task = makeTask(
        name: '备份 📦 数据',
        direction: SyncDirection.remoteToLocalCopy,
        deleteGuardEnabled: false,
        maxDelete: 120,
        modifyWindow: const Duration(milliseconds: 2000),
        sortOrder: 1.5,
      );
      final decoded = Task.fromJson(task.toJson());
      expect(decoded.toJson(), task.toJson());
    });

    test('round-trips compress task with password and excludes', () {
      final task = makeTask(
        mode: TransferMode.compress,
        direction: SyncDirection.localToRemoteCopy,
        local: const LocalRoot.saf('content://tree/primary%3ADCIM'),
        compress: const CompressConfig(
          outputPath: 'D:/Out',
          roots: [
            RootSelection(
              relPath: 'photos',
              encrypt: ZipEncryptScope.all,
              includedChildren: {'DCIM'},
            ),
          ],
          highFreq: HighFreqSpec(paths: ['photos/DCIM']),
          password: PasswordSpec(salt: 's', hash: 'h', hint: '提示'),
          exclude: ExcludeRuleSet(dirs: ['cache'], files: ['*.log']),
        ),
      );
      final decoded = Task.fromJson(task.toJson());
      expect(decoded.toJson(), task.toJson());
      expect(decoded.local.kind, LocalRootKind.saf);
      expect((decoded.remote as WebDavTarget).remoteId, 'r1');
    });

    test('同步任务读入时把历史 size 档归一为 md5', () {
      final decoded = Task.fromJson(const {
        'id': 'x',
        'direction': 'localToRemoteSync',
        'mode': 'direct',
        'checksum': 'size',
        'remote': {'kind': 'lan', 'deviceId': 'd1', 'path': ''},
      });
      expect(decoded.checksum, ChecksumPolicy.md5);
    });

    test('压缩任务保留自己的校验方式（size 档是刻意的性能取舍）', () {
      final decoded = Task.fromJson(const {
        'id': 'x',
        'direction': 'localToRemoteCopy',
        'mode': 'compress',
        'checksum': 'size',
        'remote': {'kind': 'lan', 'deviceId': 'd1', 'path': ''},
      });
      expect(decoded.checksum, ChecksumPolicy.size);
    });

    test('压缩任务缺校验方式字段时回落 size 档，不凭空多读一遍产物', () {
      final decoded = Task.fromJson(const {
        'id': 'x',
        'direction': 'localToRemoteCopy',
        'mode': 'compress',
        'remote': {'kind': 'lan', 'deviceId': 'd1', 'path': ''},
      });
      expect(decoded.checksum, ChecksumPolicy.size);
    });

    test('构造默认仍是 size 档：同步改造不改变压缩侧的缺省取舍', () {
      final task = Task(
        id: 'x',
        name: '压缩',
        direction: SyncDirection.localToRemoteCopy,
        mode: TransferMode.compress,
        local: const LocalRoot.path('D:/Data'),
        remote: const WebDavTarget(remoteId: 'r1', path: 'backup'),
        createdAt: DateTime.utc(2026, 1, 1),
        updatedAt: DateTime.utc(2026, 1, 1),
      );
      expect(task.checksum, ChecksumPolicy.size);
    });

    test('tolerates missing optional fields', () {
      final decoded = Task.fromJson(const {
        'id': 'x',
        'direction': 'localToRemoteSync',
        'remote': {'kind': 'lan', 'deviceId': 'd1', 'path': ''},
      });
      expect(decoded.mode, TransferMode.direct);
      // 同步任务的校验方式固定为 MD5：老配置里的 size 档读出来会被归一。
      expect(decoded.checksum, ChecksumPolicy.md5);
      expect(decoded.compress, isNull);
      expect(decoded.maxDelete, 500);
      expect(decoded.modifyWindow, const Duration(seconds: 1));
      expect(decoded.local.kind, LocalRootKind.path);
      expect(decoded.remote, isA<LanTarget>());
    });

    test('rejects unknown direction enum', () {
      expect(
        () => Task.fromJson(const {
          'id': 'x',
          'direction': 'sideways',
          'remote': {'kind': 'lan', 'deviceId': 'd1', 'path': ''},
        }),
        throwsFormatException,
      );
    });
  });
}
