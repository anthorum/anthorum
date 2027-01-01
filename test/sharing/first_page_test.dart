import 'package:anthorum/first_page.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

NoteRef _page(
  String name, {
  String kind = 'note',
  bool first = false,
  List<String> partOf = const [],
  String folder = 'notes',
}) => NoteRef(
  id: name,
  path: '$folder/$name.typ',
  title: name,
  kind: kind,
  outgoingLinks: const [],
  partOf: partOf,
  properties: {if (first) firstPageField: true},
);

VaultIndex _index(List<NoteRef> pages) => VaultIndex(
  notesByPath: {for (final page in pages) page.path: page},
  backlinksByTarget: const {},
);

void main() {
  test('the marked page wins, and two marks give one page everywhere', () {
    final trip = _page('trip', kind: 'trip');
    final plan = _page('plan', first: true);
    final days = _page('days', first: true);
    expect(sharedFirstPage(_index([trip, plan])), plan.path);
    expect(sharedFirstPage(_index([trip, plan, days])), days.path);
    expect(sharedFirstPage(_index([days, trip, plan])), days.path);
  });

  test('without a mark: what the maker named, else the list of pages', () {
    final trip = _page('trip', kind: 'trip');
    final day = _page('day', partOf: ['trip']);
    final index = _index([trip, day]);
    expect(sharedFirstPage(index, shareOpen: day.path), day.path);
    expect(sharedFirstPage(index), isNull);
    expect(sharedFirstPage(index, shareOpen: 'boards/a.board.json'), isNull);
    expect(sharedFirstPage(_index([])), isNull);
  });

  test('a course pack does not choose for the vault it went into', () {
    final lesson = _page('start', first: true, folder: 'projects/course');
    expect(markedFirstPage([lesson], packs: ['course']), isNull);
    expect(markedFirstPage([lesson]), lesson.path);
  });

  test('shared vault ignores installed pack marks', () {
    final lesson = _page('start', first: true, folder: 'projects/course');
    final own = _page('own', first: true);
    expect(sharedFirstPage(_index([lesson, own]), packs: ['course']), own.path);
  });

  test('failed new mark restores the old mark', () async {
    final old = _page('old', first: true);
    final next = _page('next');
    var oldSource =
        '#show: anthorum.note.with(id: "old", title: "old", kind: "note", first_page: true)\n';
    final result = await markFirstPage(_index([old, next]), next, (
      note,
      change,
    ) async {
      if (note.id == 'next') return false;
      oldSource = change(oldSource);
      return true;
    });
    expect(result, isFalse);
    expect(isFirstPage(scanNote(old.path, oldSource)), isTrue);
  });

  test('a mark that only the open page holds unsaved goes back', () async {
    String page(String id, {bool first = false}) =>
        '#show: anthorum.note.with(id: "$id", title: "$id", kind: "note"'
        '${first ? ', properties: ("$firstPageField": true,)' : ''})\n';
    for (final open in ['old', 'next']) {
      final source = {'old': page('old', first: true), 'next': page('next')};
      final index = _index([
        for (final MapEntry(:key, :value) in source.entries)
          scanNote('notes/$key.typ', value),
      ]);
      final result = await markFirstPage(
        index,
        index.notesByPath['notes/next.typ']!,
        (note, change) async {
          // The editor takes the text, and its save fails.
          source[note.id] = change(source[note.id]!);
          return note.id != open;
        },
      );
      expect(result, isFalse);
      expect(
        [
          for (final MapEntry(:key, :value) in source.entries)
            if (isFirstPage(scanNote('notes/$key.typ', value))) key,
        ],
        ['old'],
        reason: '$open is open',
      );
    }
  });

  test('marking a page takes the mark off the other, and back', () async {
    final source = {
      for (final name in ['plan', 'days'])
        'notes/$name.typ':
            '#import "/_system/anthorum.typ" as anthorum\n'
            '#show: anthorum.note.with(id: "$name", title: "$name", '
            'kind: "note")\n\nText of $name\n',
    };
    VaultIndex index() => _index([
      for (final MapEntry(:key, :value) in source.entries) scanNote(key, value),
    ]);
    Future<bool> write(NoteRef note, String Function(String) change) async {
      source[note.path] = change(source[note.path]!);
      return true;
    }

    Future<void> tap(String name) =>
        markFirstPage(index(), index().notesByPath['notes/$name.typ']!, write);
    await tap('plan');
    expect(sharedFirstPage(index()), 'notes/plan.typ');
    await tap('days');
    expect(index().notes.where(isFirstPage).map((n) => n.id), ['days']);
    await tap('days');
    expect(sharedFirstPage(index()), isNull);
    expect(source['notes/plan.typ'], endsWith('Text of plan\n'));
  });
}
