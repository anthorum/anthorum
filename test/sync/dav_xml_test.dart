import 'dart:io';

import 'package:anthorum/desktop_updater.dart';
import 'package:anthorum/nextcloud_sync/dav_xml.dart';
import 'package:anthorum/screenshots_pull.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a question names only what is asked for', () {
    expect(
      propfindBody(const ['d:getetag']),
      '<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop>'
      '<d:getetag/></d:prop></d:propfind>',
    );
    expect(
      propfindBody(const ['d:getetag', 'oc:checksums']),
      '<?xml version="1.0"?><d:propfind xmlns:d="DAV:" '
      'xmlns:oc="http://owncloud.org/ns"><d:prop>'
      '<d:getetag/><oc:checksums/></d:prop></d:propfind>',
    );
  });

  test('only a whole multistatus document counts as an answer', () {
    expect(isWholeMultistatus('<d:multistatus xmlns:d="DAV:"/>\n'), isTrue);
    expect(isWholeMultistatus('<multistatus></multistatus>'), isTrue);
    expect(isWholeMultistatus('<d:multistatus><d:response>'), isFalse);
    expect(isWholeMultistatus('<html>Sign in</html>'), isFalse);
    expect(isWholeMultistatus(''), isFalse);
  });

  test('the screenshots inbox reads names, folders, sizes and dates', () {
    const root = '/remote.php/dav/files/me/In%20box/';
    final items = parseScreenshotsPropfind(
      '<d:multistatus xmlns:d="DAV:">'
      '<d:response><d:href>$root</d:href><d:resourcetype><d:collection/>'
      '</d:resourcetype></d:response>'
      '<d:response><d:href>https://cloud.example.org${root}2026/</d:href>'
      '<d:resourcetype><d:collection/></d:resourcetype></d:response>'
      '<d:response><d:href>${root}a%20b.png</d:href><d:resourcetype/>'
      '<d:getcontentlength>12</d:getcontentlength>'
      '<d:getlastmodified>Tue, 01 Dec 2026 10:00:00 GMT</d:getlastmodified>'
      '</d:response>'
      '<d:response><d:href>${root}c.png</d:href>'
      '<d:getlastmodified>yesterday</d:getlastmodified></d:response>'
      '<d:response><d:href>/elsewhere/d.png</d:href></d:response>'
      '<d:response><d:status>no name</d:status></d:response>'
      '</d:multistatus>',
      root,
    );
    expect(items, [
      (path: '', isFolder: true, size: null, modified: null),
      (path: '2026/', isFolder: true, size: null, modified: null),
      (
        path: 'a b.png',
        isFolder: false,
        size: 12,
        modified: DateTime.utc(2026, 12, 1, 10),
      ),
      (path: 'c.png', isFolder: false, size: null, modified: null),
    ]);
  });

  test('an update that does not match its checksum is deleted', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.write(
        request.uri.path == '/app' ? 'other bytes' : '0' * 64,
      );
      await request.response.close();
    });
    final folder = await Directory.systemTemp.createTemp('update');
    addTearDown(() => folder.delete(recursive: true));
    final base = 'http://127.0.0.1:${server.port}';
    final target = File('${folder.path}/app');
    await expectLater(
      downloadUpdate(
        UpdateInfo(
          version: '9.9.9',
          notes: '',
          zipUrl: '$base/app',
          digestUrl: '$base/app.sha256',
          htmlUrl: base,
        ),
        target,
      ),
      throwsA(isA<UpdateNotVerified>()),
    );
    expect(target.existsSync(), isFalse);
  });
}
