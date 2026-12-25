import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/markdown_article_import.dart';
import 'package:anthorum/web_article.dart';
import 'package:anthorum/widgets/screenshot_strip.dart' show incomingOnDay;
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/scanner.dart' show scanNote;
import 'package:flutter_test/flutter_test.dart';
import 'package:typst_flutter/typst_flutter.dart';

/// A made-up page with what real ones have around the article.
String page({String charset = 'utf-8', String title = 'Moss on old walls'}) {
  final paragraph =
      'Moss needs no soil. It drinks from the air, holds on to stone, and '
      'grows a little every wet winter, year after year, in the shade. ';
  return '''<!doctype html><html lang="en"><head><meta charset="$charset">
<title>$title</title>
<meta name="author" content="Mara Example">
<meta property="og:site_name" content="Garden Letters">
<script>track("hidden script")</script></head><body>
<nav><a href="/">Home</a> <a href="/shop">Our shop menu</a></nav>
<article><h1>$title</h1>
<p>${paragraph * 3}</p>
<h2>Where it grows</h2>
<p>${paragraph * 3} See <a href="/ferns">the page on ferns</a> and
<a href="javascript:alert(1)">a trap</a>.</p>
<img src="/moss.png" alt="Moss">
<ul><li>North walls</li><li>Roof tiles</li></ul>
<p>${paragraph * 3}</p></article>
<footer>Cookie settings and adverts</footer></body></html>''';
}

Future<MarkdownTypstResult> converter({
  required String markdown,
  required String title,
  String? baseUrl,
}) async => MarkdownTypstResult(
  typst: '= $title\n\n$markdown\n',
  diagnostics: const [],
);

void main() {
  late HttpServer server;
  late void Function(HttpRequest request) answer;
  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => answer(request));
  });
  tearDown(() => server.close(force: true));
  String at(String path) => 'http://127.0.0.1:${server.port}$path';

  void serve(List<int> bytes, {String type = 'text/html', int status = 200}) {
    answer = (request) {
      request.response
        ..statusCode = status
        ..headers.set('content-type', type)
        ..add(bytes)
        ..close();
    };
  }

  test('a shared address becomes a note with the readable text', () async {
    serve(utf8.encode(page()));
    final fetched = await fetchWebPage(at('/moss'));
    final markdown = webArticleMarkdown(
      fetched,
      address: at('/moss'),
      day: '2026-12-24',
    );
    final draft = await buildMarkdownArticleDraft(
      bytes: utf8.encode(markdown),
      sourceName: '127.0.0.1',
      converter: converter,
    );
    expect(draft.title, 'Moss on old walls');
    expect(draft.properties['url'], at('/moss'));
    expect(draft.properties['author'], 'Mara Example');
    expect(draft.properties['site'], 'Garden Letters');
    final text = draft.typstSource;
    expect(text, contains('Moss needs no soil.'));
    expect(text, contains('## Where it grows'));
    expect(text, contains('[the page on ferns](${at('/ferns')})'));
    expect(text, contains('![Moss](${at('/moss.png')})'));
    expect(text, contains('North walls'));
    for (final clutter in [
      'Our shop menu',
      'Cookie settings',
      'hidden script',
      'javascript:',
    ]) {
      expect(text, isNot(contains(clutter)));
    }

    // It waits in Incoming on the day it was saved.
    final note = scanNote('articles/moss.typ', text);
    final index = VaultIndex(
      notesByPath: {note.path: note},
      backlinksByTarget: const {},
    );
    expect(incomingOnDay(index, '2026-12-24'), [note]);
    expect(incomingOnDay(index, '2026-12-25'), isEmpty);
  });

  test('a redirect gives the address links are read against', () async {
    final bytes = utf8.encode(page());
    answer = (request) {
      if (request.uri.path == '/short') {
        request.response.redirect(Uri.parse('/long/moss'));
        return;
      }
      request.response
        ..headers.set('content-type', 'text/html')
        ..add(bytes)
        ..close();
    };
    expect((await fetchWebPage(at('/short'))).url, at('/long/moss'));
  });

  test('a page that comes in drops is given up', () async {
    answer = (request) async {
      request.response
        ..headers.set('content-type', 'text/html')
        ..bufferOutput = false;
      try {
        for (var i = 0; i < 100; i++) {
          request.response.write('<p>');
          await request.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await request.response.close();
      } catch (_) {
        // The reader went away.
      }
    };
    await expectLater(
      fetchWebPage(at('/a'), total: const Duration(milliseconds: 200)),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('a missing page and a file are final, a broken site is not', () async {
    serve(const [], status: 404);
    await expectLater(
      fetchWebPage(at('/a')),
      throwsA(isA<WebPageUnreadable>()),
    );
    serve(const [1, 2], type: 'application/pdf');
    await expectLater(
      fetchWebPage(at('/a')),
      throwsA(isA<WebPageUnreadable>()),
    );
    serve(utf8.encode('x' * 200));
    await expectLater(
      fetchWebPage(at('/a'), maxBytes: 100),
      throwsA(isA<WebPageUnreadable>()),
    );
    serve(const [], status: 503);
    await expectLater(fetchWebPage(at('/a')), throwsA(isA<HttpException>()));
  });

  test('a page without an article is refused', () {
    expect(
      () => webArticleMarkdown(
        (url: 'https://example.org/', html: '<html><body></body></html>'),
        address: 'https://example.org/',
        day: '2026-12-24',
      ),
      throwsA(isA<WebPageUnreadable>()),
    );
  });

  test('a book-long page is read in seconds, whole and in order', () {
    final body = [
      for (var i = 0; i < 3000; i++)
        '<p>Line $i of <b>moss</b>, which needs no soil and grows, year after '
            'year, a little on the old wall in the shade.</p>',
    ].join();
    final watch = Stopwatch()..start();
    final markdown = webArticleMarkdown(
      (
        url: 'https://example.org/',
        html:
            '<html><head><title>Moss</title></head><body><article>'
            '<ul><li>one</li><li>two</li></ul>$body</article></body></html>',
      ),
      address: 'https://example.org/',
      day: '2026-12-24',
    );
    // It took a minute and a half in one piece.
    expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
    final lines = RegExp(
      r'^Line (\d+) of \*\*moss\*\*,',
      multiLine: true,
    ).allMatches(markdown).map((m) => int.parse(m[1]!));
    expect(lines, List.generate(3000, (i) => i));
    expect(markdown, matches(RegExp(r'\*\s+one\n\*\s+two\n\nLine 0 ')));
  });

  test('a title with quotes and line breaks stays one field', () {
    final markdown = webArticleMarkdown(
      (
        url: 'https://example.org/',
        html: page(title: 'He said: &quot;no&quot;\n---\nstatus: done'),
      ),
      address: 'https://example.org/',
      day: '2026-12-24',
    );
    expect(markdown, contains(r'title: "He said: \"no\" --- status: done"'));
  });

  test('older character sets are read', () {
    Uint8List bytes(List<int> text) =>
        Uint8List.fromList([...latin1.encode('<meta charset='), ...text]);
    expect(
      decodeWebPage(
        bytes([
          ...latin1.encode('windows-1251>'),
          ...[0xCC, 0xEE, 0xF5, 0x20, 0xB8, 0x20, 0xBF, 0x20, 0xB3, 0xFF],
        ]),
      ),
      endsWith('Мох ё ї ія'),
    );
    expect(
      decodeWebPage(Uint8List.fromList([0x80, 0xE7, 0x93]), 'windows-1252'),
      '€ç“',
    );
    expect(
      () => decodeWebPage(Uint8List.fromList([0x82, 0xA0]), 'shift_jis'),
      throwsA(isA<WebPageUnreadable>()),
    );
  });
}
