// How far a book is read, from the place kept for each chapter (ID.63).

import 'package:anthorum/book_progress.dart';
import 'package:anthorum/things.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/book_strip.dart';
import 'package:anthorum/widgets/reading_mode.dart';
import 'package:anthorum_core/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

NoteRef _page(String name, String kind, [List<String> of = const []]) =>
    NoteRef(
      id: name,
      path: 'notes/books/$name.typ',
      title: name,
      kind: kind,
      partOf: of,
      outgoingLinks: const [],
    );

final _book = _page('Manual', 'paper');
final _chapters = [
  for (var i = 1; i <= 12; i++)
    _page('${'$i'.padLeft(2, '0')} Part', 'chapter', ['Manual']),
];

/// Chapter [number] opened at minute [minute].
RecentNote _read(
  int number,
  int minute,
  double progress, {
  bool finished = false,
}) => RecentNote(
  path: _chapters[number - 1].path,
  openedAt: DateTime(2026, 1, 1, 10, minute),
  progress: progress,
  finished: finished,
);

BookProgress _progress(List<RecentNote> recent) =>
    BookProgress(_chapters, recent);

void main() {
  test('the chapters of a book are in reading order', () {
    final things = Things([_book, ..._chapters.reversed]);
    expect(BookProgress.chaptersOf(things, _book), _chapters);
    expect(BookProgress.chaptersOf(things, _chapters.first), isEmpty);
  });

  test('Continue opens the chapter that was left, or the one after it', () {
    expect(_progress([]).line, '12 chapters');
    expect(_progress([]).next, _chapters.first);

    final inside = _progress([_read(7, 9, .5), _read(1, 1, 1)]);
    expect(inside.line, 'Chapter 7 of 12');
    expect(inside.next, _chapters[6]);
    expect(inside.isFinished(0), isTrue);
    expect(inside.fraction, closeTo(1.5 / 12, .001));

    expect(_progress([_read(7, 9, 1)]).line, 'Chapter 8 of 12');
    // The end was read, but chapters before it were not.
    expect(_progress([_read(12, 9, 1), _read(1, 1, 1)]).next, _chapters[1]);
    final all = _progress([for (var i = 12; i > 0; i--) _read(i, i, 1)]);
    expect(all.done, isTrue);
    expect(all.fraction, 1);
    expect(all.line, 'Finished · 12 chapters');
  });

  test('Continue follows a finished book that is read again', () {
    BookProgress again(int chapter, double at) => _progress([
      _read(chapter, 30, at, finished: true),
      for (var i = 12; i > 0; i--)
        if (i != chapter) _read(i, i, 1),
    ]);
    expect(again(5, .4).next, _chapters[4]);
    expect(again(5, .4).line, 'Chapter 5 of 12');
    expect(again(5, 1).done, isTrue);
    // Scrolled back after the end.
    expect(again(12, .9).done, isTrue);
  });

  test('a finished chapter opened again stays finished, on every device', () {
    final here = _read(1, 9, 0);
    final there = _read(1, 1, 1);
    for (final merged in [here.merge(there), there.merge(here)]) {
      expect(merged.progress, 0);
      expect(merged.finished, isTrue);
      expect(RecentNote.tryParse(merged.toJson())!.finished, isTrue);
    }
  });

  testWidgets('the strip continues, and its list marks finished chapters', (
    tester,
  ) async {
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BookStrip(
            progress: _progress([_read(3, 9, .4), _read(1, 1, 1)]),
            onRead: opened.add,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Continue'));
    expect(opened, [_chapters[2].path]);

    await tester.tap(find.text('Chapter 3 of 12'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(find.text('40%'), findsOneWidget);
    await tester.tap(find.text('02 Part'));
    await tester.pumpAndSettle();
    expect(opened.last, _chapters[1].path);
  });

  testWidgets('the reader keeps the place when the app goes out of sight', (
    tester,
  ) async {
    final kept = <double>[];
    var next = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ReadingMode(
          source: List.generate(80, (i) => 'Paragraph $i.').join('\n\n'),
          path: _chapters.first.path,
          title: 'Chapter 1 of 12',
          onNext: () => next++,
          fontScale: 1,
          nightMode: false,
          onExit: () {},
          onPreferencesChanged: (_, _) async {},
          onProgress: (_, progress) async => kept.add(progress),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Chapter 1 of 12'), findsOneWidget);
    expect(find.text('Next chapter'), findsNothing);
    final scroll = find.byKey(const Key('reading-scroll'));
    await tester.drag(scroll, const Offset(0, -400));
    await tester.pumpAndSettle();
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(kept.single, inExclusiveRange(0, 1));
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }

    await tester.fling(scroll, const Offset(0, -9000), 9000);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next chapter'));
    expect(next, 1);
  });
}
