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

  group('仅压缩选中的文件夹', () {
    // 带根目录散文件的一套条目：勾选清单要同时覆盖文件夹、空文件夹与散文件。
    // `empty-dir` 在文件树里不存在（树只按文件建目录节点），只能从清单里选到。
    Map<String, FsEntry> withLooseFiles() {
      final when = DateTime.utc(2026, 1, 1);
      FsEntry file(String path) =>
          FsEntry(path: path, isDirectory: false, size: 3, modified: when);
      FsEntry dir(String path) => FsEntry(path: path, isDirectory: true);
      return {
        for (final path in ['empty-dir', 'folder-a', 'folder-b'])
          path: dir(path),
        for (final path in [
          'folder-a/x.txt',
          'folder-b/y.txt',
          'a.txt',
          'b.txt',
        ])
          path: file(path),
      };
    }

    CompressTaskEditorController build({CompressConfig? initial}) =>
        CompressTaskEditorController(
          sourcePath: '/data/src',
          entries: withLooseFiles(),
          initial:
              initial ??
              const CompressConfig(outputPath: '/data/out', roots: []),
        );

    test('开关默认关闭，清单照样列出所有一级子文件夹与散文件', () {
      final controller = build();
      expect(controller.onlySelected, isFalse);
      // 目录在前、文件在后，各自按名称排序；空目录同样在清单里。
      expect(controller.selectionItems.map((item) => item.relPath), [
        'empty-dir',
        'folder-a',
        'folder-b',
        'a.txt',
        'b.txt',
      ]);
      expect(controller.selectionItems.first.isDirectory, isTrue);
      expect(controller.selectedItemCount, 0);
    });

    test('打开开关后默认一个都不选中，保存会被拦下', () {
      final controller = build();
      controller.setOnlySelected(true);

      expect(controller.selectedItemCount, 0);
      // 未勾选的根仍留在配置里，只是标记成未选中：执行器据此跳过压缩，
      // 同时把它当成过期产物，在差异里显示待删除、执行时清掉旧包。
      expect(controller.build().roots.where((root) => root.selected), isEmpty);
      expect(controller.validate(), contains('compress.selection.empty'));
    });

    test('只勾 folder-a 与 b.txt：勾中的进白名单，未勾的根标记为未选中', () {
      final controller = build();
      controller.setOnlySelected(true);
      controller.toggleItem('folder-a');
      controller.toggleItem('b.txt');

      final config = controller.build();
      expect(config.onlySelected, isTrue);
      expect(config.selectedItems, {'folder-a', 'b.txt'});
      expect(config.roots.map((root) => '${root.relPath}:${root.selected}'), [
        'empty-dir:false',
        'folder-a:true',
        'folder-b:false',
      ]);
      // 散文件不产包，所以 roots 里不该出现它。
      expect(controller.validate(), isEmpty);
    });

    test('只勾根目录散文件也能保存：它们只复制、不压缩', () {
      final controller = build();
      controller.setOnlySelected(true);
      controller.toggleItem('b.txt');

      final config = controller.build();
      expect(controller.selectedItemCount, 1);
      expect(config.selectedItems, {'b.txt'});
      // 一个文件夹都没勾，roots 全为未选中，但这仍是合法任务。
      expect(config.roots.where((root) => root.selected), isEmpty);
      expect(controller.validate(), isEmpty);
      expect(config.validate(), isEmpty);
    });

    test('只勾空文件夹也能保存：空目录照旧进 roots', () {
      final controller = build();
      controller.setOnlySelected(true);
      controller.toggleItem('empty-dir');

      final config = controller.build();
      // 空目录不在文件树里，只能从清单生成——少了这条就永远压不出空文件夹。
      expect(config.roots.map((root) => '${root.relPath}:${root.selected}'), [
        'empty-dir:true',
        'folder-a:false',
        'folder-b:false',
      ]);
      expect(controller.validate(), isEmpty);
      expect(config.validate(), isEmpty);
    });

    test('勾选的文件夹可以设加密范围并计入口令要求', () {
      final controller = build();
      controller.setOnlySelected(true);
      controller.toggleItem('empty-dir');
      controller.setScope('empty-dir', ZipEncryptScope.all);

      expect(controller.needsPassword, isTrue);
      expect(
        controller
            .build()
            .roots
            .firstWhere((root) => root.relPath == 'empty-dir')
            .encrypt,
        ZipEncryptScope.all,
      );
    });

    test('勾选项全被排除规则挡住时拦下', () {
      final controller = CompressTaskEditorController(
        sourcePath: '/data/src',
        entries: withLooseFiles(),
        initial: const CompressConfig(
          outputPath: '/data/out',
          roots: [],
          exclude: ExcludeRuleSet(dirs: ['folder-a']),
          onlySelected: true,
          selectedItems: {'folder-a'},
        ),
      );

      expect(controller.validate(), contains('compress.selection.excluded'));
    });

    test('取消勾选就退回未选中，重复切换不会留下脏状态', () {
      final controller = build();
      controller.setOnlySelected(true);
      controller.toggleItem('folder-b');
      expect(controller.isItemSelected('folder-b'), isTrue);

      controller.toggleItem('folder-b');
      expect(controller.isItemSelected('folder-b'), isFalse);
      expect(controller.build().selectedItems, isEmpty);
    });

    test('关掉开关后勾选清单留着，再打开接着用', () {
      final controller = build();
      controller.setOnlySelected(true);
      controller.toggleItem('folder-a');

      controller.setOnlySelected(false);
      expect(controller.build().onlySelected, isFalse);
      // 关着时 roots 恢复成全部一级文件夹。
      expect(controller.build().roots.map((root) => root.relPath), [
        'folder-a',
        'folder-b',
      ]);

      controller.setOnlySelected(true);
      expect(controller.isItemSelected('folder-a'), isTrue);
    });

    test('排除规则命中的项不可勾选，也进不了清单结果', () {
      final controller = CompressTaskEditorController(
        sourcePath: '/data/src',
        entries: withLooseFiles(),
        initial: const CompressConfig(
          outputPath: '/data/out',
          roots: [],
          exclude: ExcludeRuleSet(dirs: ['folder-b']),
        ),
      );
      controller.setOnlySelected(true);

      final blocked = controller.selectionItems.firstWhere(
        (item) => item.relPath == 'folder-b',
      );
      expect(blocked.selectable, isFalse);

      controller.toggleItem('folder-b');
      expect(controller.isItemSelected('folder-b'), isFalse);
    });

    test('编辑已有任务：回填开关与勾选，清单里已消失的项被剔除', () {
      final controller = build(
        initial: const CompressConfig(
          outputPath: '/data/out',
          roots: [RootSelection(relPath: 'folder-a')],
          onlySelected: true,
          selectedItems: {'folder-a', 'gone.txt'},
        ),
      );

      expect(controller.onlySelected, isTrue);
      expect(controller.isItemSelected('folder-a'), isTrue);
      // 源目录里已经没有 gone.txt：留着只会在界面上显示成勾不上的幽灵项。
      expect(controller.selectedItems, ['folder-a']);
    });
  });
}
