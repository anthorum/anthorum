import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/reading_log.dart';

void main() {
  test('an import of highlights is logged once a day per book', () {
    final line = readingLogLine('Tides', verb: 'Highlights');
    expect(line, '- Highlights: Tides');
    final once = applyReadingLog('Day', 'Tides', line, rated: false);
    expect(once, 'Day\n\n== Reading\n- Highlights: Tides\n');
    expect(applyReadingLog(once, 'Tides', line, rated: false), once);
  });

  group('firstSeenArticles', () {
    NoteRef article(
      String id,
      String path,
      String title, {
      String kind = 'article',
    }) => NoteRef(
      id: id,
      path: path,
      title: title,
      kind: kind,
      outgoingLinks: const [],
      tags: const [],
    );

    test('seeds all current article ids without logging', () {
      final result = firstSeenArticles([
        article('a', 'articles/a.typ', 'Alpha'),
        article('b', 'articles/b.typ', 'Beta'),
      ], null);
      expect(result.titles, isEmpty);
      expect(result.seen, {'a', 'b'});
      expect(result.changed, true);
      expect(result.bulk, 0);
    });

    test('unchanged scan reports no change', () {
      final result = firstSeenArticles(
        [article('a', 'articles/a.typ', 'Alpha')],
        {'a'},
      );
      expect(result.changed, false);
      expect(result.titles, isEmpty);
    });

    test('new article reports a change', () {
      final result = firstSeenArticles([
        article('a', 'articles/a.typ', 'Alpha'),
      ], <String>{});
      expect(result.changed, true);
      expect(result.titles, ['Alpha']);
      expect(result.bulk, 0);
    });

    test('bulk scans suppress titles above the limit but retain ids', () {
      List<NoteRef> batch(int count) => [
        for (var i = 0; i < count; i++)
          article('$i', 'articles/$i.typ', 'Title $i'),
      ];
      final eleven = firstSeenArticles(batch(11), <String>{});
      expect(eleven.titles, isEmpty);
      expect(eleven.bulk, 11);
      expect(eleven.seen, {for (var i = 0; i < 11; i++) '$i'});
      expect(eleven.changed, true);
      final ten = firstSeenArticles(batch(10), <String>{});
      expect(ten.titles, hasLength(10));
      expect(ten.bulk, 0);
    });

    test('returns unseen article titles sorted by path', () {
      final result = firstSeenArticles(
        [
          article('c', 'articles/c.typ', 'Gamma'),
          article('a', 'articles/a.typ', 'Alpha'),
          article('b', 'articles/b.typ', 'Beta'),
        ],
        {'a'},
      );
      expect(result.titles, ['Beta', 'Gamma']);
      expect(result.seen, {'a', 'b', 'c'});
    });

    test('ignores non-articles and articles outside articles directory', () {
      final result = firstSeenArticles([
        article('note', 'notes/n.typ', 'Note', kind: 'note'),
        article('elsewhere', 'archive/x.typ', 'Elsewhere'),
      ], <String>{});
      expect(result.titles, isEmpty);
      expect(result.seen, isEmpty);
    });

    test('returned seen set makes the next scan empty', () {
      final first = firstSeenArticles([
        article('a', 'articles/a.typ', 'Alpha'),
      ], <String>{});
      final second = firstSeenArticles([
        article('a', 'articles/a.typ', 'Alpha'),
      ], first.seen);
      expect(second.titles, isEmpty);
      expect(second.seen, {'a'});
    });

    test('never logs an article with an empty id or title', () {
      final result = firstSeenArticles([
        article('', 'articles/a.typ', 'Alpha'),
        article('b', 'articles/b.typ', ''),
      ], <String>{});
      expect(result.titles, isEmpty);
      expect(result.seen, isEmpty);
    });
  });

  test('finished', () {
    expect(readingLogLine('A'), '- Read: A');
  });

  test('deleted line', () {
    expect(readingLogLine('A', verb: 'Deleted'), '- Deleted: A');
  });

  test('deleted line ignores rating and url', () {
    expect(
      readingLogLine('A', rating: 'shit', url: 'https://x.io', verb: 'Deleted'),
      '- Deleted: A',
    );
  });

  test('stars', () {
    expect(readingLogLine('A', rating: '3'), '- Read: A — ★★★☆☆');
  });

  test('trashed without url', () {
    expect(readingLogLine('A', rating: 'shit'), '- Read: A — 🗑');
  });

  test('trashed with url', () {
    expect(
      readingLogLine('A', rating: 'shit', url: ' https://x.io/a?b=1 '),
      '- Read: A — 🗑 #link("https://x.io/a?b=1")',
    );
  });

  test('quote escaped', () {
    expect(
      readingLogLine('A', rating: 'shit', url: 'https://x.io/"q'),
      r'- Read: A — 🗑 #link("https://x.io/\"q")',
    );
  });

  group('applyReadingLog', () {
    test('appends under a new Reading heading, keeping existing text', () {
      expect(
        applyReadingLog('= Day\nnote\n', 'A', '- Read: A', rated: false),
        '= Day\nnote\n\n== Reading\n- Read: A\n',
      );
    });

    test('is applied to the current text, so a concurrent edit survives', () {
      const edited = '= Day\nwritten meanwhile\n\n== Reading\n- Read: B\n';
      final out = applyReadingLog(edited, 'A', '- Read: A', rated: false);
      expect(out, contains('written meanwhile'));
      expect(out, endsWith('- Read: B\n- Read: A\n'));
    });

    test('rating upgrades the finished line instead of duplicating', () {
      expect(
        applyReadingLog(
          '== Reading\n- Read: A\n',
          'A',
          '- Read: A — ★★★☆☆',
          rated: true,
        ),
        '== Reading\n- Read: A — ★★★☆☆\n',
      );
    });

    test('rating replaces an existing rating and trash replaces stars', () {
      const source = '== Reading\n- Read: T — ★★★☆☆\n';
      final rated = applyReadingLog(
        source,
        'T',
        '- Read: T — ★★★★★',
        rated: true,
      );
      expect(rated, '== Reading\n- Read: T — ★★★★★\n');
      expect(
        applyReadingLog(
          rated,
          'T',
          '- Read: T — 🗑 #link("https://x.io")',
          rated: true,
        ),
        '== Reading\n- Read: T — 🗑 #link("https://x.io")\n',
      );
    });

    test('ratings count as logged, but a rated call replaces the rating', () {
      const source = '== Reading\n- Read: T — ★★★☆☆\n';
      expect(applyReadingLog(source, 'T', '- Read: T', rated: false), source);
    });

    test('titles containing em dash are matched exactly for each verb', () {
      for (final verb in ['Read', 'Added', 'Deleted']) {
        final source = '== Reading\n- $verb: Foo — Bar\n';
        expect(
          applyReadingLog(
            source,
            'Foo — Baz',
            '- $verb: Foo — Baz',
            rated: false,
          ),
          '$source- $verb: Foo — Baz\n',
        );
      }
    });

    test('a shorter title is distinct from a title with a suffix', () {
      const source = '== Reading\n- Read: Foo — Bar\n';
      expect(
        applyReadingLog(source, 'Foo', '- Read: Foo', rated: false),
        '$source- Read: Foo\n',
      );
    });

    test('nested lines stay with their item before the appended line', () {
      expect(
        applyReadingLog(
          '== Reading\n- Read: A\n  - my note on A\n',
          'B',
          '- Read: B',
          rated: false,
        ),
        '== Reading\n- Read: A\n  - my note on A\n- Read: B\n',
      );
    });

    test('re-rating keeps the position among other lines and nested lines', () {
      const source =
          '== Reading\n- Read: S\n- Read: T — ★★★☆☆\n  - note on T\n- Added: T\n- Read: U\n';
      expect(
        applyReadingLog(source, 'T', '- Read: T — ★★★★★', rated: true),
        '== Reading\n- Read: S\n- Read: T — ★★★★★\n  - note on T\n- Added: T\n- Read: U\n',
      );
    });

    test('rating one title leaves a title that extends it alone', () {
      const source = '== Reading\n- Read: Foo — Bar — ★★★☆☆\n';
      expect(
        applyReadingLog(source, 'Foo', '- Read: Foo — ★★★★★', rated: true),
        '$source- Read: Foo — ★★★★★\n',
      );
    });

    test('same title twice with the same line is unchanged', () {
      const source = '== Reading\n- Read: T\n';
      expect(applyReadingLog(source, 'T', '- Read: T', rated: false), source);
    });

    test('already logged today is left unchanged', () {
      const source = '== Reading\n- Read: A — ★★★☆☆\n';
      expect(applyReadingLog(source, 'A', '- Read: A', rated: false), source);
    });

    test('deleted line does not collide with the read line', () {
      expect(
        applyReadingLog(
          '== Reading\n- Read: A\n',
          'A',
          '- Deleted: A',
          rated: false,
        ),
        '== Reading\n- Read: A\n- Deleted: A\n',
      );
    });

    test('same deleted line is deduplicated', () {
      const source = '== Reading\n- Deleted: A\n';
      expect(
        applyReadingLog(source, 'A', '- Deleted: A', rated: false),
        source,
      );
    });

    test('inserts before text typed after the reading list', () {
      expect(
        applyReadingLog(
          'Text\n\n== Reading\n- Read: A\n\ntyped after\n',
          'B',
          '- Read: B',
          rated: false,
        ),
        'Text\n\n== Reading\n- Read: A\n- Read: B\n\ntyped after\n',
      );
    });

    test('inserts before the next heading', () {
      expect(
        applyReadingLog(
          '== Reading\n- Read: A\n\n== Next\nx\n',
          'B',
          '- Read: B',
          rated: false,
        ),
        '== Reading\n- Read: A\n- Read: B\n\n== Next\nx\n',
      );
    });

    test('prose mentioning the heading does not count as a heading', () {
      expect(
        applyReadingLog(
          'See == Reading later\nnote\n',
          'A',
          '- Read: A',
          rated: false,
        ),
        'See == Reading later\nnote\n\n== Reading\n- Read: A\n',
      );
    });

    test('text outside the list does not block a new reading line', () {
      expect(
        applyReadingLog(
          'Met: A\n\n== Reading\n- Read: B\n',
          'A',
          '- Read: A',
          rated: false,
        ),
        'Met: A\n\n== Reading\n- Read: B\n- Read: A\n',
      );
    });

    test('text after the list does not count as an already logged line', () {
      expect(
        applyReadingLog(
          '== Reading\n- Read: A\n\ntyped - Read: B\n',
          'B',
          '- Read: B',
          rated: false,
        ),
        '== Reading\n- Read: A\n- Read: B\n\ntyped - Read: B\n',
      );
    });

    test('rating upgrades a finished line inside the reading list', () {
      expect(
        applyReadingLog(
          '== Reading\n- Read: A\n\nnote\n',
          'A',
          '- Read: A — ★★★☆☆',
          rated: true,
        ),
        '== Reading\n- Read: A — ★★★☆☆\n\nnote\n',
      );
    });

    test('recognizes a reading heading with trailing spaces', () {
      expect(
        applyReadingLog(
          '== Reading  \n- Read: A\n',
          'B',
          '- Read: B',
          rated: false,
        ),
        '== Reading  \n- Read: A\n- Read: B\n',
      );
    });
  });
}
