import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  const day =
      '= 2026-10-24\n\n'
      '- 10:27 \n'
      r'+ https://www.reddit.com/r/unsloth/comments/1wz/google\_releases\_gemma/'
      '\n'
      '+ see https://github.com/VERT-sh/VERT.\n'
      '+ #link("https://kept.example/x")[kept]\n'
      '// https://comment.example/\n'
      '+ #tylog.ref-note("a")[done https://inside.example/]\n';
  final article = NoteRef(
    id: 'art-1',
    path: 'articles/a.typ',
    title: 'Google releases [Gemma]',
    outgoingLinks: const [],
  );

  test('finds bare links only, unescaped, without trailing punctuation', () {
    expect(bareLinks(day).map((l) => l.url), [
      'https://www.reddit.com/r/unsloth/comments/1wz/google_releases_gemma/',
      'https://github.com/VERT-sh/VERT',
    ]);
  });

  test('replaces the bare link with a titled article link, once', () {
    const url =
        'https://www.reddit.com/r/unsloth/comments/1wz/google_releases_gemma/';
    final out = linkArticle(day, url, article);
    expect(
      out,
      contains(
        r'+ #tylog.ref-note("art-1")[Google releases \[Gemma\]]'
        '\n',
      ),
    );
    expect(linkArticle(out, url, article), out);
    expect(linkArticle(day, 'https://nowhere.example/', article), day);
  });

  test('uses the URL host when the article title is blank', () {
    const url = 'https://www.youtube.com/watch?v=abc';
    const source = '+ $url\n';
    final blankTitle = NoteRef(
      id: 'youtube',
      path: 'articles/youtube.typ',
      title: '  ',
      outgoingLinks: const [],
    );

    expect(
      linkArticle(source, url, blankTitle),
      '+ #tylog.ref-note("youtube")[youtube.com]\n',
    );
  });

  test('the result compiles', () {
    if (Process.runSync('which', ['typst']).exitCode != 0) {
      markTestSkipped('typst not on PATH');
      return;
    }
    final root = Directory.current.path.endsWith('packages/anthorum_core')
        ? Directory.current.parent.parent.path
        : Directory.current.path;
    final dir = Directory('$root/.dart_tool/anthorum_article_links_test')
      ..createSync(recursive: true);
    addTearDown(() => dir.deleteSync(recursive: true));
    final out = linkArticle(day, 'https://github.com/VERT-sh/VERT', article);
    final file = File('${dir.path}/d.typ')
      ..writeAsStringSync('#import "/typst/tylog/lib.typ" as tylog\n$out');
    final result = Process.runSync('typst', [
      'compile',
      '--root',
      root,
      file.path,
      '${file.path}.pdf',
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}\n$out');
  });

  test('links in code, strings and comments stay as they are', () {
    const url = 'https://code.example/a';
    for (final source in [
      '```sh\ncurl $url\n```\n',
      'use `$url` here\n',
      '#link(\n  "$url",\n)[a]\n',
      '#show: tylog.note.with(\n  id: "a",\n  properties: ("url": "$url"),\n)\n',
      '#let home = "$url"\n',
      '/* one\n$url\n*/\n',
    ]) {
      expect(bareLinks(source), isEmpty, reason: source);
      expect(linkArticle(source, url, article), source);
    }
  });

  test('links around code are still found', () {
    const url = 'https://code.example/a';
    for (final source in [
      '`x` $url\n',
      '#show: tylog.note.with(id: "a")\n\n$url\n',
      '#let a = 1\n$url\n',
      'a "quote $url\n',
      '#table(\n  [\n  $url\n  ],\n)\n$url\n',
      r'\` '
          '$url\n',
      '`` $url',
    ]) {
      expect(bareLinks(source).map((l) => l.url).toSet(), {
        url,
      }, reason: source);
    }
  });

  test('links inside code blocks and after calls stay as they are', () {
    const source =
        '#{\n  let a = 1 // https://a.example\n  [see]\n  fetch("https://b.example")\n}\n'
        '#("https://c.example", 1)\n'
        '#if x { "https://d.example" }\n'
        '#x.at("a").replace("https://e.example", "")\n'
        '#for i in (1, 2) {\n  https://f.example\n}\n';
    expect(bareLinks(source), isEmpty);
    expect(
      bareLinks('$source\nand https://g.example here').single.url,
      'https://g.example',
    );
    expect(
      bareLinks('#{ 1 } https://h.example').single.url,
      'https://h.example',
    );
  });

  test('brackets belong to an address in pairs', () {
    for (final (text, url) in [
      ('https://a.example/x_(band)', 'https://a.example/x_(band)'),
      ('https://a.example/x_(band).', 'https://a.example/x_(band)'),
      (r'https://a.example/x\_(band)', 'https://a.example/x_(band)'),
      ('(see https://a.example/x)', 'https://a.example/x'),
      ('(see https://a.example/x_(band))', 'https://a.example/x_(band)'),
      ('#text[https://a.example/x]', null),
      ('[https://a.example/x]', 'https://a.example/x'),
      ('https://a.example/x_(b_(c)_d)/e', 'https://a.example/x_(b_(c)_d)/e'),
    ]) {
      expect(bareLinks(text).map((l) => l.url), [?url], reason: text);
    }
  });
}
