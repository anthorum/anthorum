import 'package:anthorum/calendar_feeds.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

NoteRef _note(
  String id, {
  String kind = 'event',
  String title = 'Example',
  String? date = '2026-12-28',
  List<String> tags = const [],
  Map<String, Object?> properties = const {'event_type': 'own'},
}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: title,
  kind: kind,
  date: date,
  tags: tags,
  properties: properties,
  outgoingLinks: const [],
  modifiedMillis: DateTime.utc(2026, 12, 20).millisecondsSinceEpoch,
);

TaskRef _task(
  String id, {
  String text = 'Buy paint',
  String status = 'todo',
  String? due = '2026-12-29',
  String? scheduled,
  String? recurrence,
  List<String> tags = const [],
  String notePath = 'notes/page.typ',
}) => TaskRef(
  id: id,
  notePath: notePath,
  text: text,
  status: status,
  due: due,
  scheduled: scheduled,
  recurrence: recurrence,
  tags: tags,
);

String _export(
  List<NoteRef> notes,
  List<TaskRef> tasks, {
  Set<String> feedPaths = const {},
}) => exportIcsCalendar(
  VaultIndex(
    notesByPath: {
      for (final task in tasks)
        task.notePath: _note('page', kind: 'note', date: null),
      for (final n in notes) n.path: n,
    },
    backlinksByTarget: const {},
    tasks: tasks,
  ),
  now: DateTime(2026, 12, 24, 12),
  feedPaths: feedPaths,
);

void main() {
  test('one event and one dated task read back from the calendar', () {
    final events = parseIcsCalendar(
      _export(
        [
          _note(
            'show',
            title: 'Exhibition; opening, day one',
            properties: const {
              'event_type': 'own',
              'start': '2026-12-28T18:30',
              'end': '2026-12-28T20:00',
              'place': 'Hall 2, Example Street',
            },
          ),
        ],
        [_task('t1')],
      ),
    );
    expect(events, hasLength(2));
    expect(events.first.title, 'Exhibition; opening, day one');
    expect(events.first.date, '2026-12-28');
    expect(events.first.properties['start'], startsWith('2026-12-28T18:30'));
    expect(events.first.properties['end'], startsWith('2026-12-28T20:00'));
    expect(events.first.properties['rooms'], 'Hall 2, Example Street');
    expect(events.last.title, 'Buy paint');
    expect(events.last.date, '2026-12-29');
  });

  test('a day without a time is a whole day; a clock time belongs to it', () {
    final whole = _export([_note('a')], const []);
    expect(whole, contains('DTSTART;VALUE=DATE:20261228\r\n'));
    expect(whole, contains('DTEND;VALUE=DATE:20261229\r\n'));
    final timed = parseIcsCalendar(
      _export([
        _note('a', properties: const {'event_type': 'own', 'start': '9:15'}),
      ], const []),
    ).single;
    expect(timed.properties['start'], startsWith('2026-12-28T09:15'));
    expect(timed.properties['end'], startsWith('2026-12-28T10:15'));
  });

  test('private, finished, old, consultation and feed items stay out', () {
    final out = _export(
      [
        _note('secret', tags: const ['private']),
        _note('page', kind: 'note', date: null),
        _note('diary', kind: 'note', date: null, tags: const ['private']),
        _note('talk', properties: const {'event_type': 'consultation'}),
        _note('class', properties: const {'source_status': 'current'}),
        _note('feed'),
        _note('old', date: '2026-10-01'),
      ],
      [
        _task('done', status: 'done'),
        _task('dropped', status: 'cancelled'),
        _task('undated', due: null),
        _task('tagged', tags: const ['private']),
        _task('hidden', notePath: 'notes/diary.typ'),
        _task('past', due: '2026-10-01'),
      ],
      feedPaths: {'notes/feed.typ'},
    );
    expect(out, isNot(contains('BEGIN:VEVENT')));
    expect(parseIcsCalendar(out), isEmpty);
  });

  test('a private task stays out however the tag is written', () {
    for (final tag in ['Private', 'PRIVATE', '#private', ' private ']) {
      final out = _export(const [], [
        _task('t', tags: [tag]),
      ]);
      expect(out, isNot(contains('BEGIN:VEVENT')), reason: tag);
    }
  });

  test('a task on a page the index does not know yet waits for it', () {
    final out = exportIcsCalendar(
      VaultIndex(
        notesByPath: const {},
        backlinksByTarget: const {},
        tasks: [_task('t', notePath: 'notes/new.typ')],
      ),
      now: DateTime(2026, 12, 24),
    );
    expect(out, isNot(contains('BEGIN:VEVENT')));
  });

  test('three tasks with one id on one page stay three events', () {
    final out = parseIcsCalendar(
      _export(const [], [_task('same'), _task('same'), _task('same')]),
    );
    expect({for (final e in out) e.id}, hasLength(3));
  });

  test('a rule calendars refuse is left out; an end is a day', () {
    for (final rule in ['FREQ=BOGUS', 'FREQ=HOURLY', 'FREQ=DAILY;INTERVAL=X']) {
      final out = _export(const [], [_task('t', recurrence: rule)]);
      expect(out, contains('BEGIN:VEVENT'), reason: rule);
      expect(out, isNot(contains('RRULE')), reason: rule);
    }
    expect(
      _export(const [], [
        _task('t', recurrence: 'FREQ=DAILY;UNTIL=20270101T000000Z'),
      ]),
      contains('RRULE:FREQ=DAILY;UNTIL=20270101\r\n'),
    );
  });

  test('a repeat with a time goes out as its next date', () {
    for (final (rule, date) in [
      ('RRULE:FREQ=DAILY', '2026-12-24'),
      ('RRULE:FREQ=WEEKLY', '2026-12-29'),
      ('RRULE:FREQ=MONTHLY', '2027-01-06'),
      ('RRULE:FREQ=WEEKLY;BYDAY=MO,FR', '2026-12-25'),
    ]) {
      final out = _export(const [], [
        _task('t', due: '2026-10-06T09:00', recurrence: rule),
      ]);
      expect(
        parseIcsCalendar(out).single.properties['start'],
        startsWith('${date}T09:00'),
        reason: rule,
      );
    }
  });

  test('a timed repeat with an end or month days moves on too', () {
    // Today is 24 December 2026; the repeat starts on Tuesday 6 October.
    for (final (rule, date) in [
      ('FREQ=DAILY;COUNT=100', '2026-12-24'),
      ('FREQ=DAILY;UNTIL=20270101T000000Z', '2026-12-24'),
      ('FREQ=MONTHLY;BYMONTHDAY=15', '2027-01-15'),
      ('FREQ=MONTHLY;BYMONTHDAY=-1', '2026-12-31'),
      ('FREQ=WEEKLY;INTERVAL=2;BYDAY=TU,TH', '2026-12-29'),
      ('FREQ=YEARLY', '2027-10-06'),
      ('FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=3', '2027-02-03'),
      // Ended: its last date, still there for 30 days.
      ('FREQ=DAILY;COUNT=60', '2026-12-04'),
    ]) {
      final out = _export(const [], [
        _task('t', due: '2026-10-06T09:00', recurrence: 'RRULE:$rule'),
      ]);
      expect(
        parseIcsCalendar(out).single.properties['start'],
        startsWith('${date}T09:00'),
        reason: rule,
      );
    }
    final ended = _export(const [], [
      _task(
        't',
        due: '2026-10-06T09:00',
        recurrence: 'RRULE:FREQ=DAILY;COUNT=9',
      ),
    ]);
    expect(ended, isNot(contains('BEGIN:VEVENT')));
  });

  test('a far-off year and a control character do not break the file', () {
    final out = _export(const [], [
      _task('someday', due: '9999-12-31'),
      _task('pasted', text: 'Buy\u000bpaint\u0000'),
    ]);
    expect(parseIcsCalendar(out).single.title, 'Buy paint ');
    expect(out, isNot(contains('\u0000')));
  });

  test('writes no path, note text or id, and the same text twice', () {
    String once() => _export([_note('surname-visit')], [_task('t1')]);
    expect(once(), once());
    expect(once(), isNot(contains('notes/')));
    expect(once(), isNot(contains('surname-visit')));
  });

  test('two tasks with one id stay two events', () {
    final out = parseIcsCalendar(
      _export(const [], [
        _task('same', notePath: 'notes/a.typ'),
        _task('same', notePath: 'notes/b.typ'),
      ]),
    );
    expect({for (final e in out) e.id}, hasLength(2));
  });

  test('a whole-day repeat goes out, a broken or timed one does not', () {
    final daily = _export(const [], [
      _task('t', due: '2026-10-01', recurrence: 'RRULE:FREQ=WEEKLY;BYDAY=MO'),
    ]);
    expect(daily, contains('RRULE:FREQ=WEEKLY;BYDAY=MO\r\n'));
    for (final (due, rule) in [
      ('2026-12-29', 'FREQ=DAILY\r\nATTENDEE:x'),
      ('2026-12-29T09:00', 'RRULE:FREQ=DAILY'),
    ]) {
      final out = _export(const [], [_task('t', due: due, recurrence: rule)]);
      expect(out, contains('BEGIN:VEVENT'));
      expect(out, isNot(contains('RRULE')));
      expect(out, isNot(contains('ATTENDEE')));
    }
  });

  test('long titles fold at 75 bytes and read back whole', () {
    final title = 'Reunião de família às três 🎨 ' * 8;
    final out = _export(const [], [_task('t', text: title)]);
    for (final line in out.split('\r\n')) {
      expect(line.runes.fold(0, (n, r) => n + _bytes(r)), lessThan(76));
    }
    expect(parseIcsCalendar(out).single.title, title.trim());
  });

  test('a line break in a title cannot start a new calendar line', () {
    final out = _export(const [], [_task('t', text: 'One\r\nLOCATION:x')]);
    expect(out, contains(r'SUMMARY:One\nLOCATION:x'));
  });

  test('a timed repeat on the last weekday of a month moves on', () {
    // Today is 24 December 2026; the repeat starts on Tuesday 6 October.
    for (final (rule, date) in [
      ('FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;COUNT=12', '2026-12-31'),
      ('FREQ=MONTHLY;BYDAY=TU;BYSETPOS=2;COUNT=12', '2027-01-12'),
      ('FREQ=MONTHLY;BYDAY=2TU', '2027-01-12'),
      ('FREQ=MONTHLY;BYDAY=-1FR', '2026-12-25'),
      ('FREQ=YEARLY;BYMONTH=11;BYDAY=4TH', '2027-11-25'),
      ('FREQ=WEEKLY;INTERVAL=2;WKST=SU;BYDAY=TU,SU', '2026-12-27'),
      ('FREQ=YEARLY;BYYEARDAY=-1', '2026-12-31'),
    ]) {
      final out = _export(const [], [
        _task('t', due: '2026-10-06T09:00', recurrence: 'RRULE:$rule'),
      ]);
      expect(
        parseIcsCalendar(out).single.properties['start'],
        startsWith('${date}T09:00'),
        reason: rule,
      );
    }
  });

  test('pages are read together, and a private one is left out', () async {
    final notes = [
      for (var i = 0; i < 20; i++) _note('n$i', title: 'Event $i'),
    ];
    var open = 0, most = 0;
    final out = await exportIcsCalendarNow(
      VaultIndex(
        notesByPath: {for (final n in notes) n.path: n},
        backlinksByTarget: const {},
      ),
      now: DateTime(2026, 12, 24, 12),
      read: (path) async {
        most = ++open > most ? open : most;
        await Future<void>.delayed(Duration.zero);
        open--;
        return path == 'notes/n3.typ' ? '#tylog.tag("private")' : 'Text';
      },
    );
    expect(most, greaterThan(1));
    expect('BEGIN:VEVENT'.allMatches(out), hasLength(19));
    expect(out, isNot(contains('SUMMARY:Event 3\r')));
  });
}

int _bytes(int rune) => rune < 0x80
    ? 1
    : rune < 0x800
    ? 2
    : rune < 0x10000
    ? 3
    : 4;
