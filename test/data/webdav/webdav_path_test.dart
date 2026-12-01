import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/webdav/webdav_path.dart';

void main() {
  group('WebDavPath', () {
    test('split and normalize drop empty segments', () {
      expect(WebDavPath.split('/Camera//2026/'), ['Camera', '2026']);
      expect(WebDavPath.normalize('/Camera//2026/'), 'Camera/2026');
      expect(WebDavPath.normalize(''), '');
    });

    test('stripBasePath removes decoded base prefix', () {
      expect(WebDavPath.stripBasePath('/dav/', '/dav/'), '');
      expect(WebDavPath.stripBasePath('/dav/Camera', '/dav/'), 'Camera');
      expect(
        WebDavPath.stripBasePath('/dav/摄影/照片 1.jpg', '/dav'),
        '摄影/照片 1.jpg',
      );
      expect(WebDavPath.stripBasePath('/other/x', '/dav/'), 'other/x');
    });

    test('dirname and basename', () {
      expect(WebDavPath.dirname('Camera/2026/a.jpg'), 'Camera/2026');
      expect(WebDavPath.dirname('a.jpg'), '');
      expect(WebDavPath.basename('Camera/2026/a.jpg'), 'a.jpg');
      expect(WebDavPath.basename('Camera'), 'Camera');
    });
  });
}
