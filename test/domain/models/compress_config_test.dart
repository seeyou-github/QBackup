import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/models/compress_config.dart';
import 'package:qbackup/domain/rules/rule_codec.dart';

void main() {
  group('CompressConfig.artifactName', () {
    const config = CompressConfig(
      outputPath: 'D:/Out',
      roots: [RootSelection(relPath: 'photos')],
      highFreq: HighFreqSpec(paths: ['photos/DCIM'], suffix: '_hot'),
    );

    test('normal artifact', () {
      expect(config.artifactName(rootName: 'photos'), 'photos.zip');
    });

    test('high frequency artifact', () {
      expect(
        config.artifactName(rootName: 'photos', highFrequency: true),
        'photos_hot.zip',
      );
    });

    test('encrypted artifact', () {
      expect(
        config.artifactName(rootName: 'photos', encrypted: true),
        'photos_enc.zip',
      );
      expect(
        config.artifactName(
          rootName: 'photos',
          highFrequency: true,
          encrypted: true,
        ),
        'photos_hot_enc.zip',
      );
    });
  });

  group('defaultEncryptedSuffixFor', () {
    test('没有提示时用固定的 _【加密】', () {
      expect(defaultEncryptedSuffixFor(null), defaultEncryptedSuffix);
      expect(defaultEncryptedSuffixFor('   '), defaultEncryptedSuffix);
    });

    test('有提示时把提示内容包进 _【】 里', () {
      expect(defaultEncryptedSuffixFor('123'), '_【123】');
      expect(defaultEncryptedSuffixFor('  家里的 NAS '), '_【家里的 NAS】');
    });

    test('提示里的路径分隔符会被替换，避免生成非法后缀', () {
      expect(defaultEncryptedSuffixFor('a/b\\c'), '_【a-b-c】');
    });

    test('提示里自带的方括号会被剥掉，避免套成两层', () {
      expect(defaultEncryptedSuffixFor('【重要】'), '_【重要】');
    });
  });

  group('CompressConfig.hasEncryption', () {
    test('ignores unselected roots', () {
      const config = CompressConfig(
        outputPath: 'D:/Out',
        roots: [
          RootSelection(
            relPath: 'a',
            selected: false,
            encrypt: ZipEncryptScope.all,
          ),
          RootSelection(relPath: 'b'),
        ],
      );
      expect(config.hasEncryption, isFalse);
    });

    test('detects selected encrypted roots', () {
      const config = CompressConfig(
        outputPath: 'D:/Out',
        roots: [RootSelection(relPath: 'a', encrypt: ZipEncryptScope.normal)],
      );
      expect(config.hasEncryption, isTrue);
    });
  });

  group('CompressConfig.validate', () {
    const password = PasswordSpec(salt: 'salt', hash: 'hash');

    test('valid config has no errors', () {
      const config = CompressConfig(
        outputPath: 'D:/Out',
        roots: [RootSelection(relPath: 'photos')],
        exclude: ExcludeRuleSet(dirs: ['cache'], files: ['*.log']),
      );
      expect(config.validate(), isEmpty);
    });

    test('requires output path and roots', () {
      const config = CompressConfig(outputPath: ' ', roots: []);
      final errors = config.validate();
      expect(errors, contains('compress.outputPath.empty'));
      expect(errors, contains('compress.roots.empty'));
    });

    test('rejects duplicate roots case-insensitively', () {
      const config = CompressConfig(
        outputPath: 'D:/Out',
        roots: [
          RootSelection(relPath: 'Photos'),
          RootSelection(relPath: 'photos'),
        ],
      );
      expect(config.validate(), contains('compress.root.duplicate: photos'));
    });

    test('rejects nested roots', () {
      const config = CompressConfig(
        outputPath: 'D:/Out',
        roots: [RootSelection(relPath: 'photos/2024')],
      );
      expect(
        config.validate(),
        contains('compress.root.notFirstLevel: photos/2024'),
      );
    });

    test('rejects traversal roots', () {
      const config = CompressConfig(
        outputPath: 'D:/Out',
        roots: [RootSelection(relPath: 'a/../b')],
      );
      expect(
        config.validate().any(
          (error) => error.startsWith('compress.root.invalid'),
        ),
        isTrue,
      );
    });

    test('requires password when roots encrypt', () {
      const config = CompressConfig(
        outputPath: 'D:/Out',
        roots: [RootSelection(relPath: 'a', encrypt: ZipEncryptScope.highFreq)],
      );
      expect(config.validate(), contains('compress.password.missing'));

      const withPassword = CompressConfig(
        outputPath: 'D:/Out',
        roots: [RootSelection(relPath: 'a', encrypt: ZipEncryptScope.highFreq)],
        password: password,
      );
      expect(withPassword.validate(), isEmpty);
    });

    test('rejects suffix containing separators', () {
      const config = CompressConfig(
        outputPath: 'D:/Out',
        roots: [RootSelection(relPath: 'a')],
        normalSuffix: 'x/y',
      );
      expect(config.validate(), contains('compress.suffix.invalid: x/y'));
    });

    test('surfaces exclude rule errors', () {
      const config = CompressConfig(
        outputPath: 'D:/Out',
        roots: [RootSelection(relPath: 'a')],
        exclude: ExcludeRuleSet(files: ['']),
      );
      expect(config.validate().any((e) => e.contains('rule.empty')), isTrue);
    });
  });

  group('CompressConfig JSON', () {
    test('round-trips full config', () {
      const config = CompressConfig(
        outputPath: 'D:/Out',
        roots: [
          RootSelection(
            relPath: 'photos',
            encrypt: ZipEncryptScope.all,
            includedChildren: {'DCIM', 'Screenshots'},
          ),
          RootSelection(relPath: 'docs', selected: false),
        ],
        highFreq: HighFreqSpec(paths: ['photos/DCIM'], suffix: '_hot'),
        normalSuffix: '_n',
        encryptedSuffix: '_safe',
        level: CompressionLevel.max,
        password: PasswordSpec(salt: 's', hash: 'h', hint: '生日'),
        exclude: ExcludeRuleSet(dirs: ['cache'], files: ['*.log']),
      );
      final decoded = CompressConfig.fromJson(config.toJson());
      expect(decoded.toJson(), config.toJson());
    });

    test('tolerates missing fields', () {
      final decoded = CompressConfig.fromJson(const {});
      expect(decoded.outputPath, '');
      expect(decoded.roots, isEmpty);
      expect(decoded.level, CompressionLevel.normal);
      expect(decoded.password, isNull);
      expect(decoded.exclude.isEmpty, isTrue);
      // 老配置没有「仅压缩选中的文件夹」：默认关闭，行为与升级前一致。
      expect(decoded.onlySelected, isFalse);
      expect(decoded.selectedItems, isEmpty);
    });

    test('round-trips onlySelected 与勾选清单', () {
      const config = CompressConfig(
        outputPath: 'D:/Out',
        roots: [RootSelection(relPath: 'folder-a')],
        onlySelected: true,
        selectedItems: {'folder-a', 'b.txt'},
      );
      final decoded = CompressConfig.fromJson(config.toJson());
      expect(decoded.onlySelected, isTrue);
      expect(decoded.selectedItems, {'folder-a', 'b.txt'});
      expect(decoded.toJson(), config.toJson());
    });
  });

  group('仅压缩选中的文件夹校验', () {
    test('开关开着却一个都没勾 → selection.empty', () {
      const config = CompressConfig(
        outputPath: 'D:/Out',
        roots: [RootSelection(relPath: 'a')],
        onlySelected: true,
      );
      expect(config.selectionEmpty, isTrue);
      expect(config.validate(), contains('compress.selection.empty'));
    });

    test('勾选项必须是合法的一级名字', () {
      const config = CompressConfig(
        outputPath: 'D:/Out',
        roots: [RootSelection(relPath: 'a')],
        onlySelected: true,
        selectedItems: {'a', 'deep/nested.txt'},
      );
      expect(
        config.validate().any(
          (e) => e.startsWith('compress.selection.invalid'),
        ),
        isTrue,
      );
    });

    test('勾选模式下根全未选中但勾了散文件 → 不算空任务', () {
      const config = CompressConfig(
        outputPath: 'D:/Out',
        roots: [
          RootSelection(relPath: 'a', selected: false),
          RootSelection(relPath: 'b', selected: false),
        ],
        onlySelected: true,
        selectedItems: {'note.txt'},
      );
      // 散文件只复制、不产包，但仍是有效配置：别按「没有可压缩的文件夹」拦。
      expect(config.validate(), isEmpty);
    });
  });
}
