import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/domain/rules/path_utils.dart';

void main() {
  group('PathUtils.normalize', () {
    test(
      'converts separators, collapses duplicates and drops dot segments',
      () {
        expect(PathUtils.normalize(r'D:\Photos\Camera\\'), 'D:/Photos/Camera');
        expect(PathUtils.normalize('/a//b/./c/'), 'a/b/c');
        expect(PathUtils.normalize('./a/./b'), 'a/b');
        expect(PathUtils.normalize('   '), '');
      },
    );

    test('keeps parent traversal for later validation', () {
      expect(PathUtils.normalize('a/../b'), 'a/../b');
    });
  });

  group('PathUtils.segments/join', () {
    test('splits normalized paths', () {
      expect(PathUtils.segments(r'\\a\\b\\'), ['a', 'b']);
      expect(PathUtils.segments(''), isEmpty);
    });

    test('joins relative paths', () {
      expect(PathUtils.join('', 'a'), 'a');
      expect(PathUtils.join('a', ''), 'a');
      expect(PathUtils.join('a/', '/b'), 'a/b');
    });
  });

  group('PathUtils relationships', () {
    test('isWithin is case-insensitive and segment-aware', () {
      expect(PathUtils.isWithin('D:/Photos/Camera', 'd:/photos'), isTrue);
      expect(PathUtils.isWithin('D:/PhotosBackup', 'D:/Photos'), isFalse);
      expect(PathUtils.isWithin('a/b', ''), isTrue);
      expect(PathUtils.isWithin('a', 'a'), isFalse);
    });

    test('samePath ignores case and separators', () {
      expect(PathUtils.samePath('D:/Photos', r'd:\photos\'), isTrue);
    });
  });

  group('PathUtils.validateRelative', () {
    test('accepts relative paths', () {
      expect(PathUtils.validateRelative('Camera/2026'), isNull);
      expect(PathUtils.validateRelative(r'Camera\2026'), isNull);
    });

    test('rejects empty, absolute and traversal paths', () {
      expect(PathUtils.validateRelative('  '), 'path.empty');
      expect(PathUtils.validateRelative('/abs'), 'path.absolute');
      expect(PathUtils.validateRelative(r'C:\abs'), 'path.absolute');
      expect(PathUtils.validateRelative(r'\\server\share'), 'path.absolute');
      expect(PathUtils.validateRelative('a/../b'), 'path.traversal');
      expect(PathUtils.validateRelative('..'), 'path.traversal');
    });
  });
}
