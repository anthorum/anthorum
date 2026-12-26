import 'package:anthorum/retrieval/recent_writes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const day = 'daily/2026/10/2026-10-22.typ';

  test('each word of the query begins a word of the page', () {
    final writes = RecentWrites()..add(day, 'Tea with Lena by the sea\n');
    expect(writes.search('tea').single.path, day);
    expect(writes.search('Tea len').single.path, day);
    expect(writes.search('tea coffee'), isEmpty);
    expect(writes.search('ea'), isEmpty);
    expect(writes.search('tea', tag: 'trip'), isEmpty);
    writes.add(day, 'Coffee\n');
    expect(writes.search('tea'), isEmpty);
    writes.add(day, null);
    expect(writes.search('coffee'), isEmpty);
  });

  test('a scan forgets only what was written before it began', () {
    final writes = RecentWrites()..add('notes/a.typ', 'Tea\n');
    final began = writes.stamp;
    writes.add('notes/b.typ', 'Tea\n');
    writes.forgetUntil(began);
    expect(writes.search('tea').single.path, 'notes/b.typ');
  });

  test('a bulk import keeps only the newest pages', () {
    final writes = RecentWrites();
    for (var i = 0; i < RecentWrites.maxPages + 5; i++) {
      writes.add('notes/$i.typ', 'Tea\n');
    }
    final hits = writes.search('tea');
    expect(hits.length, RecentWrites.maxPages);
    expect(hits.first.path, 'notes/${RecentWrites.maxPages + 4}.typ');
  });

  test('a page written again is found by its new title and tag', () {
    final writes = RecentWrites()
      ..add(
        'notes/a.typ',
        '#show: anthorum.note.with(id: "a", title: "Tea")\n',
      );
    expect(writes.search('tea').single.title, 'Tea');
    writes.add(
      'notes/a.typ',
      '#show: anthorum.note.with(id: "a", title: "Milk", tags: ("trip",))\n',
    );
    expect(writes.search('tea'), isEmpty);
    expect(writes.search('milk', tag: 'trip').single.title, 'Milk');
  });
}
