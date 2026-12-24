import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

String _page(
  String id,
  String kind,
  String body, {
  String helper = 'anthorum',
}) =>
    '#import "/_system/$helper.typ" as $helper\n\n'
    '#show: $helper.note.with(\n  id: "$id",\n  title: "$id",\n'
    '  kind: "$kind",\n  tags: ("journal",),\n)\n\n$body\n';

NoteRef _note(
  String path,
  String kind, {
  String? date,
  List<String> links = const [],
  List<AttachmentRef> attachments = const [],
  Map<String, Object?> properties = const {},
}) => NoteRef(
  id: path.split('/').last.replaceFirst('.typ', ''),
  path: path,
  title: path,
  kind: kind,
  date: date,
  outgoingLinks: links,
  attachments: attachments,
  properties: properties,
);

void main() {
  final today = DateTime(2026, 12, 24, 15);

  group('writtenWords', () {
    for (final helper in ['tylog', 'anthorum']) {
      test('counts what a reader sees, with $helper calls', () {
        final source = _page(
          'a',
          'note',
          '= Garden plan\n\nWater the *tomatoes* daily. '
              '#$helper.ref-note("sam-reed")[Sam Reed] helps.\n\n'
              '#$helper.task(id: "t-1", text: "Buy new seeds", '
              'completed: ("2026-12-01T10:00:00Z",))\n\n'
              '#link("https://example.org/a/b")[a page] https://example.org/x\n'
              '// a hidden remark\n',
          helper: helper,
        );
        // 2 + 4 + 2 + 1 + 3 + 2
        expect(writtenWords(source), 14);
      });
    }

    test('an untouched daily page has no words', () {
      final source = _page('2026-12-24', 'daily', '= 2026-12-24\n');
      expect(writtenWords(source, skipTitle: true), 0);
    });

    test('counts other alphabets', () {
      expect(writtenWords('Ещё одна строка'), 3);
    });
  });

  test('a page is from the date it carries, else from its file name', () {
    final day = DateTime.utc(2026, 3, 9);
    expect(noteDay(_note('notes/x.typ', 'note', date: '2026-03-09')), day);
    expect(noteDay(_note('notes/20260309-x.typ', 'note')), day);
    expect(noteDay(_note('daily/2026/03/2026-03-09.typ', 'daily')), day);
    expect(noteDay(_note('notes/20261399-x.typ', 'note')), isNull);
    expect(noteDay(_note('notes/x.typ', 'note')), isNull);
  });

  test('counts a year of own notes only', () async {
    final notes = [
      _note('daily/2026/03/2026-03-01.typ', 'daily', date: '2026-03-01'),
      _note('daily/2026/03/2026-03-02.typ', 'daily', date: '2026-03-02'),
      _note(
        'notes/20260303-trip.typ',
        'note',
        links: ['sam-reed', 'garden'],
        attachments: const [AttachmentRef(path: 'assets/a.png', kind: 'image')],
      ),
      _note('daily/2026/05/2026-05-10.typ', 'daily', date: '2026-05-10'),
      // An opened, empty page; last year; a day to come.
      _note('daily/2026/06/2026-06-01.typ', 'daily', date: '2026-06-01'),
      _note('daily/2025/03/2025-03-01.typ', 'daily', date: '2025-03-01'),
      _note('events/party.typ', 'event', date: '2026-12-31'),
      // Not the person's own words.
      _note('articles/soil.typ', 'article', date: '2026-04-01'),
      _note('notes/audio.typ', 'audio', date: '2026-04-02'),
      _note(
        'notes/20260404-log.typ',
        'note',
        properties: {'agent': 'some-agent'},
      ),
      _note('notes/sam-reed.typ', 'person'),
      _note('notes/garden.typ', 'place'),
    ];
    final texts = {
      'daily/2026/03/2026-03-01.typ': 'one two three',
      'daily/2026/03/2026-03-02.typ': 'one two three four five',
      'notes/20260303-trip.typ': 'one two',
      'daily/2026/05/2026-05-10.typ': 'one',
      'daily/2026/06/2026-06-01.typ': '= 2026-06-01\n',
    };
    final read = <String>[];
    final progress = <(int, int)>[];
    final recap = await countYear(
      VaultIndex(
        notesByPath: {for (final note in notes) note.path: note},
        backlinksByTarget: const {},
        problems: const [],
        tasks: const [
          TaskRef(
            id: 'habit',
            notePath: 'notes/garden.typ',
            text: 'Read',
            status: 'todo',
            completed: ['2026-03-01', '2026-03-02', '2025-12-31'],
          ),
          TaskRef(
            id: 'old',
            notePath: 'daily/2026/03/2026-03-01.typ',
            text: 'Imported',
            status: 'done',
          ),
          TaskRef(
            id: 'open',
            notePath: 'daily/2026/03/2026-03-01.typ',
            text: 'Not yet',
            status: 'todo',
          ),
        ],
      ),
      2026,
      today: today,
      read: (path) async {
        read.add(path);
        return texts[path];
      },
      onProgress: (done, total) => progress.add((done, total)),
    );

    expect(read.toSet(), texts.keys.toSet());
    expect(progress.last, (5, 5));
    expect(recap.words, 11);
    expect(recap.notes, 4);
    expect(recap.days, hasLength(4));
    expect(recap.longestStreak, 3);
    expect(recap.busiestDay, (day: DateTime.utc(2026, 3, 2), words: 5));
    expect(recap.wordsByMonth[2], 10);
    expect(recap.wordsByMonth[4], 1);
    expect(recap.tasksDone, 3);
    expect(recap.people, 1);
    expect(recap.articles, 1);
    expect(recap.recordings, 1);
    expect(recap.pictures, 1);
    expect(recap.isEmpty, isFalse);
  });

  test('a page too long to be typed in a day is left out and said', () async {
    final notes = [
      _note('daily/2026/03/2026-03-01.typ', 'daily', date: '2026-03-01'),
      _note('notes/20260302-list.typ', 'note'),
    ];
    final recap = await countYear(
      VaultIndex(
        notesByPath: {for (final note in notes) note.path: note},
        backlinksByTarget: const {},
        problems: const [],
      ),
      2026,
      today: today,
      read: (path) async =>
          path.startsWith('daily') ? 'one two' : 'word ' * (longPageWords + 1),
    );
    expect((recap.words, recap.days.length, recap.longPages), (2, 1, 1));
  });

  test('in January the recap is about the year that ended', () {
    expect(recapYear(DateTime(2026, 12)), 2026);
    expect(recapYear(DateTime(2027, 1, 31)), 2026);
    expect(recapYear(DateTime(2027, 2)), 2027);
  });

  test('usage survives its file, and a damaged file starts again', () {
    final years = {
      2026: const UsageCount().plus(12, 3.456, today).plus(1, 1, today),
    };
    final back = decodeUsage(encodeUsage(years))[2026]!;
    expect((back.letters, back.metres, back.since), (13, 4.46, '2026-12-24'));
    expect(decodeUsage('{"2026": 4'), isEmpty);
    expect(decodeUsage('{"2026": {}}'), isEmpty);
  });

  test('distances and words in things people know', () {
    expect(scrolledAs(3), '');
    expect(scrolledAs(8.8), '1 city bus');
    expect(scrolledAs(1188), '3.6 Eiffel Towers');
    expect(scrolledAs(88490), '2.1 marathons');
    expect(wayToMoon(1188), '0.0003%');
    expect(wayToMoon(0), '0%');
    expect(wayToMoon(38440000), '10.0%');
    expect(wordsAsBook(120), '');
    expect(wordsAsBook(7300), '24 book pages');
    expect(wordsAsBook(184000), '2.3 novels');
  });
}
