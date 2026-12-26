import 'dart:io';

import 'package:anthorum_ui/http_limits.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/screenshots_pull.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory local;
  late HttpServer server;
  late NextcloudConfig config;
  final answer = HttpLimits.answer, idle = HttpLimits.idle;

  setUp(() async {
    local = await Directory.systemTemp.createTemp('pull-waits');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    config = NextcloudConfig(
      serverUrl: 'http://127.0.0.1:${server.port}',
      username: 'me',
      password: 'secret',
    );
  });
  tearDown(() async {
    HttpLimits.answer = answer;
    HttpLimits.idle = idle;
    await server.close(force: true);
    await local.delete(recursive: true);
  });

  /// Lists one picture of [bytes] and [modified], then serves it.
  void serve(List<int> Function() bytes, DateTime Function() modified) =>
      server.listen((request) async {
        final response = request.response;
        if (request.method == 'PROPFIND') {
          response.statusCode = 207;
          response.write(
            '<d:multistatus xmlns:d="DAV:"><d:response>'
            '<d:href>${request.uri.path}a.png</d:href>'
            '<d:getcontentlength>${bytes().length}</d:getcontentlength>'
            '<d:getlastmodified>${HttpDate.format(modified())}'
            '</d:getlastmodified></d:response></d:multistatus>',
          );
        } else {
          response.add(bytes());
        }
        await response.close();
      });

  test('a server that says nothing ends the pull and the sending', () async {
    HttpLimits.answer = HttpLimits.idle = const Duration(milliseconds: 100);
    server.listen((_) {}); // takes the request, never answers
    await expectLater(
      pullScreenshotUploads(config, local),
      throwsA(isA<HttpException>()),
    );
    File('${local.path}/Screenshot.png').writeAsBytesSync([1]);
    await expectLater(
      sendOwnScreenshots(
        config: config,
        sources: [(dir: local, namedOnly: false)],
        since: DateTime(2000),
      ),
      throwsA(isA<HttpException>()),
    );
  });

  test('a picture replaced by one of the same size is fetched again', () async {
    var bytes = [1, 2, 3];
    var modified = DateTime.utc(2026, 12, 1, 10);
    serve(() => bytes, () => modified);
    await pullScreenshotUploads(config, local);
    expect((await pullScreenshotUploads(config, local)).downloaded, isEmpty);

    bytes = [4, 5, 6];
    modified = DateTime.utc(2026, 12, 1, 11);
    expect((await pullScreenshotUploads(config, local)).downloaded, ['a.png']);
    expect(File('${local.path}/a.png').readAsBytesSync(), bytes);
  });
}
