import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/web_article.dart' show WebPage, WebPageUnreadable;
import 'package:anthorum/web_clip_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const addOn = 'chrome-extension://abcdefghijklmnopabcdefghijklmnop';
  late WebClipServer server;
  final pages = <(WebPage, String)>[];
  setUp(() async {
    pages.clear();
    server = await WebClipServer.start((page, title) async {
      if (page.html.isEmpty) {
        throw const WebPageUnreadable('no article text was found');
      }
      pages.add((page, title));
      return (status: 'saved', title: title);
    }, port: 0);
  });
  tearDown(() => server.close());

  Future<(int, Object?)> send(
    Object? body, {
    String? origin = addOn,
    String? host,
    String path = '/page',
    String method = 'POST',
    WebClipServer? to,
  }) async {
    final client = HttpClient();
    final request = await client.open(
      method,
      '127.0.0.1',
      (to ?? server).port,
      path,
    );
    if (origin != null) request.headers.set('origin', origin);
    if (host != null) request.headers.set('host', host);
    if (method == 'POST') request.write(jsonEncode(body));
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    client.close();
    return (response.statusCode, text.isEmpty ? null : jsonDecode(text));
  }

  const page = {
    'url': 'https://example.org/moss',
    'title': 'Moss',
    'html': '<p>Moss needs no soil.</p>',
  };

  test('takes the open page from an add-on', () async {
    final (status, body) = await send(page);
    expect(status, 200);
    expect(body, {'status': 'saved', 'title': 'Moss'});
    expect(pages.single.$1.url, 'https://example.org/moss');
    expect(pages.single.$1.html, contains('Moss needs no soil.'));
    expect((await send(page, origin: 'moz-extension://0a1b2c3d-0000')).$1, 200);
    expect((await send(null, method: 'OPTIONS')).$1, 204);
  });

  test('refuses web sites, other names and other requests', () async {
    expect((await send(page, origin: 'https://example.org')).$1, 403);
    expect((await send(page, origin: null)).$1, 403);
    expect((await send(page, origin: 'null')).$1, 403);
    expect((await send(page, host: 'example.org:${server.port}')).$1, 403);
    expect((await send(null, method: 'GET')).$1, 405);
    expect((await send(page, path: '/notes')).$1, 404);
    expect((await send({...page, 'url': 'file:///etc/hosts'})).$1, 400);
    expect((await send(['x'])).$1, 400);
    expect(pages, isEmpty);
  });

  test('two presses at once are saved one after the other', () async {
    var saving = 0;
    final busy = <int>[];
    final slow = await WebClipServer.start((page, title) async {
      busy.add(++saving);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      saving--;
      if (busy.length == 1) throw StateError('one that fails stops no other');
      return (status: 'saved', title: title);
    }, port: 0);
    addTearDown(slow.close);
    final answers = await Future.wait([
      for (var i = 0; i < 3; i++) send(page, to: slow),
    ]);
    expect(busy, [1, 1, 1]);
    expect(answers.map((a) => a.$1).toList()..sort(), [200, 200, 422]);
  });

  test('says why a page was not saved', () async {
    final (status, body) = await send({...page, 'html': ''});
    expect(status, 422);
    expect((body! as Map)['error'], contains('no article text was found'));
  });

  test('the add-on in browser/ knows this address and asks for no more', () {
    final manifest =
        jsonDecode(File('browser/manifest.json').readAsStringSync()) as Map;
    expect(
      File('browser/background.js').readAsStringSync(),
      contains("'http://127.0.0.1:$kWebClipPort/page'"),
    );
    expect(
      manifest['content_security_policy'].toString(),
      contains('$kWebClipPort'),
    );
    expect(manifest['permissions'], ['activeTab', 'scripting']);
    expect(manifest['host_permissions'], ['http://127.0.0.1/*']);
  });

  test('a save that hangs holds the next one only for a while', () async {
    var calls = 0;
    final stuck = await WebClipServer.start(
      (page, title) async {
        if (++calls == 1) await Completer<void>().future;
        return (status: 'saved', title: title);
      },
      port: 0,
      limit: const Duration(milliseconds: 200),
    );
    addTearDown(stuck.close);
    unawaited(send(page, to: stuck).then((_) {}, onError: (_) {}));
    while (calls == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect((await send(page, to: stuck)).$1, 200);
  });

  test('a page that never arrives whole is given up', () async {
    final slow = await WebClipServer.start(
      (page, title) async => (status: 'saved', title: title),
      port: 0,
      limit: const Duration(milliseconds: 200),
    );
    addTearDown(slow.close);
    final socket = await Socket.connect('127.0.0.1', slow.port);
    addTearDown(socket.destroy);
    socket.write(
      'POST /page HTTP/1.1\r\nHost: 127.0.0.1:${slow.port}\r\n'
      'Origin: $addOn\r\nContent-Length: 500\r\n\r\n{"url"',
    );
    // The connection ends, with or without words.
    await socket.drain<void>().timeout(const Duration(seconds: 5));
  });
}
