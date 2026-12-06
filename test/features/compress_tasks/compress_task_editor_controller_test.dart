import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/models/fs_entry.dart';
import 'package:qbackup/domain/models/task.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';
import 'package:qbackup/features/compress_tasks/application/compress_task_editor_controller.dart';

Map<String, FsEntry> _entries() {
  final when = DateTime.utc(2026, 1, 1);
  FsEntry file(String path) =>
      FsEntry(path: path, isDirectory: false, size: 3, modified: when);
  FsEntry dir(String path) => FsEntry(path: path, isDirectory: true);
  return {
    for (final path in ['Docs', 'Docs/Hot', 'Docs/Sub', 'Pics', 'cache'])
      path: dir(path),
    for (final path in [
      'Docs/a.txt',
      'Docs/Hot/hot.txt',
      'Docs/Sub/b.txt',
      'Pics/p.txt',
      'cache/tmp.bin',
      'Pics/debug.log',
    ])
      path: file(path),
  };
}

CompressTaskEditorController _controller({
  CompressConfig? initial,
  ExcludeRuleSet exclude = const ExcludeRuleSet(),
  ExcludeRuleSet? global,
}) => CompressTaskEditorController(
  sourcePath: '/data/src',
  entries: _entries(),
  initial:
      initial ??
      CompressConfig(outputPath: '', roots: const [], exclude: exclude),
  globalExcludes: global,
);

void main() {
  test('文件树按一级子文件夹分组，默认全部选中', () {
    final controller = _controller();
    expect(controller.roots.map((root) => root.name), [
      'Docs',
      'Pics',
      'cache',
    ]);
    // 6 个文件全部参与压缩（没有勾选框，默认全选）。
    expect(controller.fileCount, 6);
    expect(controller.checksum, ChecksumPolicy.size);
  });

  test('任务级排除规则命中的目录整块置灰并标记原因', () {
    final controller = _controller(
      exclude: const ExcludeRuleSet(dirs: ['cache']),
    );
    final cache = controller.tree.topLevel.firstWhere(
      (node) => node.relPath == 'cache',
    );
    expect(cache.selectable, isFalse);
    expect(cache.excludedReason, isNotNull);
    expect(controller.fileCount, 5);
  });

  test('全局规则同样生效', () {
    final controller = _controller(
      global: const ExcludeRuleSet(files: ['**/*.log']),
    );
    final log = controller.tree.topLevel
        .firstWhere((node) => node.relPath == 'Pics')
        .sortedChildren
        .firstWhere((child) => child.name == 'debug.log');
    expect(log.selectable, isFalse);
    expect(controller.fileCount, 5);
  });

  test('高频星标：目录标了就算它下面全部高频', () {
    final controller = _controller();
    expect(controller.rootHasHighFrequency('Docs'), isFalse);

    controller.toggleHighFrequency('Docs/Hot');
    expect(controller.isHighFrequency('Docs/Hot/hot.txt'), isTrue);
    expect(controller.rootHasHighFrequency('Docs'), isTrue);
    expect(controller.rootHasHighFrequency('Pics'), isFalse);

    controller.toggleHighFrequency('Docs/Hot');
    expect(controller.rootHasHighFrequency('Docs'), isFalse);
  });

  test('加密范围写进配置并影响产物名', () {
    final controller = _controller();
    controller.setScope('Docs', ZipEncryptScope.normal);
    controller.setOutputPath('/data/out');

    final config = controller.build();
    final docs = config.roots.firstWhere((root) => root.relPath == 'Docs');
    expect(docs.encrypt, ZipEncryptScope.normal);
    expect(config.artifactName(rootName: 'Docs'), 'Docs.zip');
    expect(
      config.artifactName(rootName: 'Docs', highFrequency: true),
      'Docs_hot.zip',
    );
    expect(
      config.artifactName(rootName: 'Pics', encrypted: true),
      'Pics_enc.zip',
    );
    expect(controller.needsPassword, isTrue);
  });

  test('校验：缺输出目录、路径重叠、加密缺密码都会被拦下', () {
    final controller = _controller();
    expect(controller.validate(), contains('compress.outputPath.empty'));

    controller.setOutputPath('/data/src/zip');
    expect(
      controller.validate(),
      contains('task.compress.outputOverlapsLocal'),
    );

    controller.setOutputPath('/data/out');
    controller.setScope('Docs', ZipEncryptScope.all);
    expect(controller.validate(), contains('compress.password.missing'));
  });

  test('密码只保留摘要，明文不进配置', () {
    final controller = _controller();
    controller.setOutputPath('/data/out');
    controller.setScope('Docs', ZipEncryptScope.all);
    controller.setPasswordText('secret1234');

    final config = controller.build();
    expect(config.password, isNotNull);
    expect(config.password!.hash, isNot(contains('secret1234')));
    expect(config.password!.hash.length, 64);
    expect(controller.validate(), isEmpty);
  });

  test('老任务里的 size（大小与修改时间）档原样保留', () {
    final controller = CompressTaskEditorController(
      sourcePath: '/data/src',
      entries: _entries(),
      checksum: ChecksumPolicy.size,
    );
    // 这一档现在是正式选项，不能再被悄悄改写成 MD5。
    expect(controller.checksum, ChecksumPolicy.size);
  });

  CompressTaskEditorController fresh() => CompressTaskEditorController(
    sourcePath: '/data/src',
    entries: _entries(),
  );

  test('新任务默认后缀：高频 _Data，无提示时加密 _【加密】', () {
    final controller = fresh();
    expect(controller.highFreqSuffix, '_Data');
    expect(controller.encryptedSuffix, '_【加密】');

    controller.setHighFreqSuffix('_Hot');
    controller.setEncryptedSuffix('_Secret');
    final config = controller.build();
    expect(config.highFreq.suffix, '_Hot');
    expect(config.encryptedSuffix, '_Secret');
  });

  test('填了密码提示后加密后缀用 _【提示内容】，清空再变回', () {
    final controller = fresh();
    controller.setPasswordText('secret1234');
    controller.setPasswordHint('家里的 NAS');

    // 提示就是给人认包的线索，包进「_【】」直接落在后缀上，比一句固定的
    // 「_【密码提示】」有用。
    expect(controller.encryptedSuffix, '_【家里的 NAS】');

    // 改提示时后缀跟着走，不会停在旧提示上。
    controller.setPasswordHint('123');
    expect(controller.encryptedSuffix, '_【123】');

    controller.setPasswordHint('');
    expect(controller.encryptedSuffix, '_【加密】');
  });

  test('手改过加密后缀后，改密码提示不再覆盖', () {
    final controller = fresh();
    controller.setEncryptedSuffix('_Locked');
    controller.setPasswordHint('提示');

    expect(controller.encryptedSuffix, '_Locked');
  });
}
