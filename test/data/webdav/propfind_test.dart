import 'package:flutter_test/flutter_test.dart';
import 'package:qbackup/data/webdav/propfind.dart';

const _multistatus = '''
<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">
  <d:response>
    <d:href>/dav/</d:href>
    <d:propstat>
      <d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/%E6%91%84%E5%BD%B1/</d:href>
    <d:propstat>
      <d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/%E6%91%84%E5%BD%B1/%E7%85%A7%E7%89%87%201.jpg</d:href>
    <d:propstat>
      <d:prop>
        <d:resourcetype/>
        <d:getcontentlength>12</d:getcontentlength>
        <d:getlastmodified>Mon, 01 Dec 2026 08:00:00 GMT</d:getlastmodified>
        <d:creationdate>2026-01-02T03:04:05Z</d:creationdate>
        <d:getetag>"abc-123"</d:getetag>
        <oc:checksum>SHA1:DEADBEEF</oc:checksum>
      </d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>
''';

void main() {
  group('PropfindParser', () {
    test('parses decoded Unicode paths, size, mtime, etag and checksum', () {
      final entries = PropfindParser.parse(
        _multistatus,
        basePath: '/dav/',
        requestPath: '摄影',
      );

      expect(entries, hasLength(2));

      final root = entries[0];
      expect(root.path, '');
      expect(root.isDirectory, isTrue);

      final file = entries[1];
      expect(file.path, '摄影/照片 1.jpg');
      expect(file.isDirectory, isFalse);
      expect(file.size, 12);
      expect(file.modified, DateTime.utc(2026, 12, 1, 8));
      expect(file.created, DateTime.utc(2026, 1, 2, 3, 4, 5));
      expect(file.etag, 'abc-123');
      expect(file.serverChecksums, {'sha1': 'DEADBEEF'});
    });

    test('skips the requested resource but keeps it when asked', () {
      final listed = PropfindParser.parse(
        _multistatus,
        basePath: '/dav/',
        requestPath: '摄影',
      );
      expect(listed.map((entry) => entry.path), isNot(contains('摄影')));

      final self = PropfindParser.parse(
        _multistatus,
        basePath: '/dav/',
        requestPath: '摄影',
        skipSelf: false,
      );
      expect(self.map((entry) => entry.path), contains('摄影'));
    });

    test('prefers the 200 propstat over a 404 fallback', () {
      const xml = '''
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/a.txt</d:href>
    <d:propstat>
      <d:prop><d:getcontentlength>1</d:getcontentlength></d:prop>
      <d:status>HTTP/1.1 404 Not Found</d:status>
    </d:propstat>
    <d:propstat>
      <d:prop><d:getcontentlength>99</d:getcontentlength></d:prop>
      <d:status>HTTP/1.1 200 OK</d:status>
    </d:propstat>
  </d:response>
</d:multistatus>
''';
      final entries = PropfindParser.parse(
        xml,
        basePath: '/dav/',
        requestPath: '',
      );
      expect(entries.single.size, 99);
    });

    test('rejects malformed XML', () {
      expect(
        () => PropfindParser.parse(
          '<d:multistatus',
          basePath: '/dav/',
          requestPath: '',
        ),
        throwsA(anything),
      );
    });
  });
}
