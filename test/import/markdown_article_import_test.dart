import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/markdown_article_import.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/storage.dart';
import 'package:typst_flutter/typst_flutter.dart';
import '../support/temp_dir.dart';

void main() {
  Future<MarkdownTypstResult> fakeConverter({
    required String markdown,
    required String title,
    String? baseUrl,
  }) async => MarkdownTypstResult(
    typst: '= $title\n\n$markdown\n',
    diagnostics: const [],
  );

  test('maps YAML metadata and preserves nested values', () async {
    final draft = await buildMarkdownArticleDraft(
      bytes: utf8.encode('''---
title: Imported
aliases: [One, Two]
tags: ["#research", typst]
type: article
journal_day: 2026-07-14
url: https://example.com/post
custom:
  nested: [1, null, true]
nullable: null
---
# Imported

Body.
'''),
      sourceName: 'article.md',
      converter: fakeConverter,
    );

    expect(draft.title, 'Imported');
    expect(draft.date, '2026-07-14');
    expect(draft.tags, ['research', 'typst']);
    expect(draft.aliases, ['One', 'Two']);
    expect(draft.properties['custom'], {
      'nested': [1, null, true],
    });
    expect(draft.properties, containsPair('nullable', null));
    expect(draft.properties['import_format'], 'markdown');
    expect(draft.properties['import_source_name'], 'article.md');
    expect(draft.id, 'md-061128ccde4ce470');
    expect(draft.typstSource, contains('"custom": ("nested":'));
  });

  group('reading status is normalized at the vault boundary', () {
    Future<Map<String, Object?>> importWith(String frontmatter) async {
      final draft = await buildMarkdownArticleDraft(
        bytes: utf8.encode('---\ntitle: T\n$frontmatter---\n# T\n\nBody.\n'),
        sourceName: 'a.md',
        converter: fakeConverter,
      );
      return draft.properties;
    }

    test(
      'the legacy processed/read_status pair collapses to one stage',
      () async {
        final props = await importWith(
          'status: processed\nread_status: unread\n',
        );
        expect(props['status'], 'unread');
        expect(props.containsKey('read_status'), isFalse);
      },
    );

    test('a real reading state survives the merge, in either slot', () async {
      // read_status is the truthful one here...
      expect(
        (await importWith('status: processed\nread_status: read\n'))['status'],
        'read',
      );
      // ...and here it is status. Taking the later stage is what stops a merge
      // from walking a read article back to unread.
      expect(
        (await importWith('status: read\nread_status: unread\n'))['status'],
        'read',
      );
    });

    test('a lone legacy status is folded too', () async {
      expect((await importWith('status: processed\n'))['status'], 'unread');
      expect((await importWith('status: summarized\n'))['status'], 'extracted');
    });

    test('an article with no status keys gains none', () async {
      final props = await importWith('');
      expect(props.containsKey('status'), isFalse);
      expect(props.containsKey('read_status'), isFalse);
    });
  });

  test('uses H1 and filename fallbacks and normalizes compact date', () async {
    final fromHeading = await buildMarkdownArticleDraft(
      bytes: utf8.encode('''---
date: 20260714
---
# **Fallback** title
'''),
      sourceName: 'ignored.md',
      converter: fakeConverter,
    );
    final fromFilename = await buildMarkdownArticleDraft(
      bytes: utf8.encode('Plain body'),
      sourceName: 'Filename title.markdown',
      converter: fakeConverter,
    );

    expect(fromHeading.title, 'Fallback title');
    expect(fromHeading.date, '2026-07-14');
    expect(fromFilename.title, 'Filename title');
    expect(fromFilename.id, startsWith('md-'));
  });

  test('warns and preserves a non-article source type', () async {
    final draft = await buildMarkdownArticleDraft(
      bytes: utf8.encode('''---
title: Place
type: castle
---
Body
'''),
      sourceName: 'place.md',
      converter: fakeConverter,
    );

    expect(draft.properties['source_type'], 'castle');
    expect(draft.diagnostics.single.code, 'source-type');
    expect(draft.typstSource, contains('kind: "article"'));
  });

  test('rejects malformed UTF-8 and YAML independently', () async {
    expect(
      () => buildMarkdownArticleDraft(
        bytes: [0xC3, 0x28],
        sourceName: 'bad.md',
        converter: fakeConverter,
      ),
      throwsFormatException,
    );
    expect(
      () => buildMarkdownArticleDraft(
        bytes: utf8.encode('---\ntitle: [broken\n---\nBody'),
        sourceName: 'bad-yaml.md',
        converter: fakeConverter,
      ),
      throwsFormatException,
    );
  });

  test('classifies duplicates by stable ID or URL and source hash', () async {
    final draft = await buildMarkdownArticleDraft(
      bytes: utf8.encode('''---
title: Article
url: https://example.com/same
---
Body
'''),
      sourceName: 'article.md',
      converter: fakeConverter,
    );
    final unchanged = _note(
      id: 'older-id',
      url: 'https://example.com/same',
      hash: draft.sourceHash,
    );
    final changed = _note(id: draft.id, hash: 'old-hash');

    expect(
      classifyMarkdownDuplicate(draft, [unchanged]).kind,
      MarkdownDuplicateKind.unchanged,
    );
    expect(
      classifyMarkdownDuplicate(draft, [changed]).kind,
      MarkdownDuplicateKind.changed,
    );
    expect(
      classifyMarkdownDuplicate(draft, const []).kind,
      MarkdownDuplicateKind.newArticle,
    );
  });

  test('tracking parameters and a place on the page are one article', () async {
    Future<MarkdownDuplicateKind> found(String saved, String incoming) async {
      final draft = await buildMarkdownArticleDraft(
        bytes: utf8.encode('---\ntitle: A\nurl: "$incoming"\n---\nBody'),
        sourceName: 'a.md',
        converter: fakeConverter,
      );
      // The note keeps the address as it came.
      expect(draft.properties['url'], incoming);
      return classifyMarkdownDuplicate(draft, [
        _note(id: 'older', url: saved, hash: 'x'),
      ]).kind;
    }

    const page = 'https://example.org/a?id=1';
    for (final other in [
      '$page&utm_source=x&utm_medium=y',
      'https://example.org/a?gclid=1&id=1&fbclid=2',
      '$page&mc_cid=1&mc_eid=2&igshid=3#part',
      '$page#:~:text=rain',
    ]) {
      expect(await found(page, other), MarkdownDuplicateKind.changed);
      expect(await found(other, page), MarkdownDuplicateKind.changed);
    }
    for (final other in [
      'https://example.org/a?id=2',
      '$page#/other',
      '$page#id=7',
      '$page#!other',
      '$page&ref=x',
    ]) {
      expect(await found(page, other), MarkdownDuplicateKind.newArticle);
    }
  });

  test('adds collision suffixes without overwriting files', () async {
    final root = await Directory.systemTemp.createTemp('tylog-md-path-');
    addTearDown(() => deleteTempDir(root));
    final storage = LocalVaultStorage(root);
    await storage.writeText('articles/Title.typ', 'one');
    await storage.writeText('articles/Title (2).typ', 'two');

    expect(
      await nextMarkdownArticlePath(storage, 'Title'),
      'articles/Title (3).typ',
    );
    // A file name holds 255 bytes, and a Cyrillic letter takes two.
    final long = await nextMarkdownArticlePath(storage, 'Мох на стене ' * 20);
    await storage.writeText(long, 'long');
    expect(await storage.readText(long), 'long');
  });
  group('downloadArticleImages', () {
    test('downloads images, writes assets, and rewrites to #image', () async {
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwAD'
        'hgGAWjR9awAAAABJRU5ErkJggg==',
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        if (request.uri.path == '/miss') {
          request.response.statusCode = 404;
        } else {
          request.response.headers.contentType = ContentType('image', 'png');
          request.response.add(
            request.uri.path == '/cut.png' ? png.sublist(0, 40) : png,
          );
        }
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));
      final base = 'http://${server.address.host}:${server.port}';

      final root = await Directory.systemTemp.createTemp('tylog-md-img-');
      addTearDown(() => deleteTempDir(root));
      final storage = LocalVaultStorage(root);

      final result = await downloadArticleImages(
        typst:
            'a #link("$base/one.png")[Image: first \\[1\\] "x"] b '
            '#link("$base/miss")[Image: gone] c '
            '#link("$base/cut.png")[Image: cut] d',
        articleId: 'md-abc',
        storage: storage,
      );

      // First image downloaded and rewritten; second (404) left as a link.
      // A cut picture would stop the page from being drawn: its link stays too.
      expect(
        result.typst,
        'a #image("/assets/articles/md-abc/1.png") b '
        '#link("$base/miss")[Image: gone] c '
        '#link("$base/cut.png")[Image: cut] d',
      );
      expect(await storage.readBytes('assets/articles/md-abc/1.png'), png);
      expect(result.diagnostics.map((d) => d.code), [
        'remote-image-failed',
        'remote-image-failed',
      ]);
    });

    test('leaves typst untouched when there are no image links', () async {
      final storage = LocalVaultStorage(
        await Directory.systemTemp.createTemp('tylog-md-noimg-'),
      );
      const typst = 'Just #link("https://x.example")[a real link].';
      final result = await downloadArticleImages(
        typst: typst,
        articleId: 'md-x',
        storage: storage,
      );
      expect(result.typst, typst);
      expect(result.diagnostics, isEmpty);
    });
  });
}

NoteRef _note({required String id, String? url, required String hash}) =>
    NoteRef(
      id: id,
      path: 'articles/article.typ',
      title: 'Article',
      kind: 'article',
      outgoingLinks: const [],
      properties: {'url': ?url, 'import_sha256': hash},
    );
