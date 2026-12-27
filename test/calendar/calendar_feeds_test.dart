import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:crypto/crypto.dart';
import 'package:anthorum/calendar_feeds.dart';
import 'package:anthorum/scanner.dart';
import 'package:anthorum/vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final body = jsonEncode([
    {
      'date': '2026-10-08',
      'start': '19:00',
      'end': '21:00',
      'course': 'Ética',
      'groups': ['MCIA003N01'],
      'teachers': ['Ana'],
      'rooms': ['020'],
      'programmes': ['MCIA'],
      'degrees': ['Master'],
    },
  ]);
  test(
    'event mentions match title, course and date and prioritize edited day',
    () {
      FeedEvent event(
        String id,
        String date,
        String title, {
        String course = '',
      }) => FeedEvent(id, title, date, {
        'course': course,
        'event_type': 'lab',
        'start': '19:00',
      });
      final events = [
        event('past', '2026-10-05', 'Ética'),
        event('future', '2026-10-08', 'Ética'),
        event('edited', '2026-10-09', 'Open lab', course: 'Ética'),
        event('old', '2026-09-28', 'Ética'),
        event('far', '2026-10-21', 'Ética'),
      ];
      List<String> ids(String q) => searchFeedEvents(
        events,
        q,
        today: DateTime(2026, 10, 6),
        editedDay: '2026-10-09',
      ).map((e) => e.id).toList();
      expect(ids('Éti'), ['edited', 'future', 'past']);
      expect(ids('eti'), ['edited', 'future', 'past']);
      expect(ids('lab 8 Oct'), ['future']);
      expect(ids('2026-10-09'), ['edited']);
    },
  );
  test('classes filter and stable identity', () {
    final event = parseTimetable(body, group: 'MCIA003N01').single;
    expect(
      event.id,
      sha1
          .convert(utf8.encode('2026-10-08|19:00|Ética|MCIA003N01'))
          .toString()
          .substring(0, 16),
    );
    expect(parseTimetable(body, group: 'other'), isEmpty);
    expect(parseTimetable(body, programme: 'other'), isEmpty);
    expect(parseTimetable(body, degree: 'Master'), hasLength(1));
    expect(event.path, 'events/2026/10/${event.id}.typ');
  });
  test('ICS unfolding, escapes, TZID and UTC', () {
    final events = parseIcsCalendar(
      'BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:lab/a\r\nDTSTART;TZID=Europe/Lisbon:20261008T190000\r\nDTEND:20261008T200000Z\r\nSUMMARY:Open\r\n lab\r\nLOCATION:Room\\, 2\r\nDESCRIPTION:One\\nTwo\r\nEND:VEVENT\r\nEND:VCALENDAR',
    );
    final event = events.single;
    expect(event.id, 'lab/a');
    expect(event.title, 'Openlab');
    expect(
      DateTime.parse(event.properties['start'] as String).toUtc(),
      DateTime.utc(2026, 10, 8, 18),
    );
    expect(
      DateTime.parse(event.properties['end'] as String).toUtc(),
      DateTime.utc(2026, 10, 8, 20),
    );
    expect(event.properties['description'], 'One\nTwo');
    expect(event.path, contains('lab%2Fa.typ'));
  });
  testWidgets('event creation reuses page and preserves written body', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('anthorum_events_');
      try {
        final vault = Vault(root);
        await vault.ensureCreated();
        final event = parseTimetable(body).single;
        final metadata = NoteMetadataDraft(
          id: event.id,
          title: event.title,
          kind: 'event',
          date: event.date,
          properties: event.properties,
        );
        final path = await vault.page(
          event.title,
          kind: 'event',
          eventPath: event.path,
          metadata: metadata,
        );
        final original = await vault.storage.readText(path);
        await vault.storage.writeText(path, '$original\nMy notes\n');
        expect(
          await vault.page(
            event.title,
            kind: 'event',
            eventPath: event.path,
            metadata: metadata,
          ),
          path,
        );
        final source = await vault.storage.readText(path);
        expect(source, contains('My notes'));
        expect(source, contains('kind: "event"'));
        expect(
          replaceNoteProperty(source, 'source_status', 'cancelled'),
          contains('My notes'),
        );
      } finally {
        await root.delete(recursive: true);
      }
    });
  });

  test('feed URL: blank turns the feed off, otherwise https only', () {
    expect(isValidFeedUrl(''), isTrue);
    expect(isValidFeedUrl('https://example.org/lab.ics'), isTrue);
    expect(isValidFeedUrl('http://example.org/lab.ics'), isFalse);
    expect(isValidFeedUrl('not a url'), isFalse);
  });

  group('ICS as calendars write it', () {
    String event(String lines, {String uid = 'a', String title = 'Class'}) =>
        'BEGIN:VEVENT\nUID:$uid\nSUMMARY:$title\n$lines\nEND:VEVENT';
    List<FeedEvent> parse(List<String> events) => parseIcsCalendar(
      'BEGIN:VCALENDAR\n${events.join('\n')}\nEND:VCALENDAR',
      now: DateTime(2026, 10, 10),
    );
    DateTime utc(FeedEvent event, [String key = 'start']) =>
        DateTime.parse(event.properties[key] as String).toUtc();

    test('Windows zone names are known, an unknown one is local time', () {
      final events = parse([
        event('DTSTART;TZID=W. Europe Standard Time:20261008T190000'),
        event(
          'DTSTART;TZID="(UTC+01:00) Amsterdam, Berlin":20261008T190000',
          uid: 'b',
        ),
      ]);
      expect(utc(events.first), DateTime.utc(2026, 10, 8, 17));
      expect(events.last.properties['start'], '2026-10-08T19:00:00.000');
    });

    test('an alarm keeps its own text', () {
      final events = parse([
        event(
          'DTSTART:20261008T190000Z\nDESCRIPTION:Bring paper\n'
          'BEGIN:VALARM\nDESCRIPTION:Reminder\nSUMMARY:Alarm\nEND:VALARM',
        ),
      ]);
      expect(events.single.title, 'Class');
      expect(events.single.properties['description'], 'Bring paper');
    });

    test('a broken event is left out, a calendar of them fails', () {
      final broken = event('DTSTART:soon');
      expect(
        parse([broken, event('DTSTART:20261008T190000Z', uid: 'b')]).single.id,
        'b',
      );
      expect(() => parse([broken]), throwsFormatException);
    });

    test('a repeat is on each of its dates, at the same hour', () {
      final events = parse([
        event(
          'DTSTART;TZID=Europe/Lisbon:20261012T190000\n'
          'DTEND;TZID=Europe/Lisbon:20261012T210000\n'
          'RRULE:FREQ=WEEKLY;UNTIL=20261102T190000Z\n'
          'EXDATE;TZID=Europe/Lisbon:20261019T190000',
        ),
      ]);
      expect(events.map(utc), [
        DateTime.utc(2026, 10, 12, 18),
        // Winter time since 25 October.
        DateTime.utc(2026, 10, 26, 19),
        DateTime.utc(2026, 11, 2, 19),
      ]);
      expect(utc(events.last, 'end'), DateTime.utc(2026, 11, 2, 21));
      expect(events.map((e) => e.id), [
        'a',
        'a@20261026T190000Z',
        'a@20261102T190000Z',
      ]);
      expect(events.map((e) => e.path).toSet(), hasLength(3));
    });

    test('one moved and one cancelled date replace their own only', () {
      final events = parse([
        event(
          'RECURRENCE-ID:20261013T090000Z\nDTSTART:20261014T100000Z',
          title: 'Moved',
        ),
        event('DTSTART:20261012T090000Z\nRRULE:FREQ=DAILY;COUNT=4'),
        event(
          'RECURRENCE-ID:20261014T090000Z\nDTSTART:20261014T090000Z\n'
          'STATUS:CANCELLED',
        ),
      ]);
      expect(
        {for (final e in events) e.id: utc(e)},
        {
          'a': DateTime.utc(2026, 10, 12, 9),
          'a@20261015T090000Z': DateTime.utc(2026, 10, 15, 9),
          'a@20261013T090000Z': DateTime.utc(2026, 10, 14, 10),
        },
      );
      expect(events.last.title, 'Moved');
    });

    test('a week that starts on Sunday, as Google and Outlook write it', () {
      List<String> dates(String rule) => [
        for (final e in parse([event('DTSTART;VALUE=DATE:20261103\n$rule')]))
          e.date,
      ];
      expect(dates('RRULE:FREQ=WEEKLY;WKST=SU;COUNT=3;BYDAY=TU'), [
        '2026-11-03',
        '2026-11-10',
        '2026-11-17',
      ]);
      // The two examples of RFC 5545, moved to a Tuesday of 2026: only the
      // start of the week differs.
      const every2 = 'RRULE:FREQ=WEEKLY;INTERVAL=2;COUNT=4;BYDAY=TU,SU;WKST=';
      expect(dates('${every2}MO'), [
        '2026-11-03',
        '2026-11-08',
        '2026-11-17',
        '2026-11-22',
      ]);
      expect(dates('${every2}SU'), [
        '2026-11-03',
        '2026-11-15',
        '2026-11-17',
        '2026-11-29',
      ]);
      expect(
        dates(
          'RRULE:FREQ=WEEKLY;INTERVAL=2;UNTIL=20261117;BYDAY=TU,SU;WKST=SU',
        ),
        ['2026-11-03', '2026-11-15', '2026-11-17'],
      );
      // In some months only: the count is of the dates in them.
      expect(
        dates(
          'RRULE:FREQ=WEEKLY;INTERVAL=2;COUNT=6;BYMONTH=11,1;BYDAY=TU,SU;'
          'WKST=SU',
        ),
        [
          '2026-11-03',
          '2026-11-15',
          '2026-11-17',
          '2026-11-29',
          '2027-01-10',
          '2027-01-12',
        ],
      );
    });

    test('a rule that cannot be read leaves the other events', () {
      final events = parse([
        event('DTSTART:20261008T190000Z\nRRULE:FREQ=DAILY;BROKEN'),
        event('DTSTART:20261009T190000Z', uid: 'b'),
      ]);
      expect(events.map((e) => e.id), ['a', 'b']);
    });

    test('a repeat without an end stops a year from now', () {
      final events = parse([
        event('DTSTART;VALUE=DATE:20200106\nRRULE:FREQ=WEEKLY'),
        event('DTSTART:20261001T090000Z\nRRULE:FREQ=SECONDLY', uid: 'b'),
        event('DTSTART:20261001T090000Z\nRRULE:FREQ=SOMETIMES', uid: 'c'),
        event(
          'DTSTART:20261001T090000Z\nRRULE:FREQ=DAILY;UNTIL=20261003;COUNT=2',
          uid: 'd',
        ),
      ]);
      final weekly = events.where((e) => e.id.startsWith('a')).toList();
      expect(weekly.first.date, '2020-01-06');
      expect(weekly[1].date, '2026-07-13');
      expect(weekly[1].id, 'a@20260713');
      expect(weekly.last.date, '2027-10-04');
      expect(events, hasLength(weekly.length + 3));
    });
  });
}
