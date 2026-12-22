import 'package:anthorum/calendar_feeds.dart';
import 'package:anthorum/models.dart';
import 'package:anthorum/review_queue.dart';
import 'package:anthorum/screenshot_events.dart';
import 'package:anthorum/widgets/screenshot_strip.dart';
import 'package:flutter_test/flutter_test.dart';

AudioProposal _item(
  String? date, {
  String? time,
  String kind = 'agenda',
  String source = 'screenshot',
}) => AudioProposal(
  'shot:a:0',
  'screenshots/2026/12/a.typ',
  'Concert',
  kind,
  date,
  source: source,
  time: time,
);

void main() {
  final captured = DateTime(2026, 12, 11, 20, 46);
  String? auto(AudioProposal item, {String text = '', DateTime? at}) =>
      automaticEventDate(item, captured: at ?? captured, text: text);

  test('only what was ahead of the screenshot is added', () {
    expect(auto(_item('2026-12-28', time: '23:59')), '2026-12-28');
    expect(auto(_item('2026-12-28')), '2026-12-28');
    expect(auto(_item('2026-12-11', time: '21:30')), '2026-12-11');
    // Chat and journal times, today's date on a page, past posts.
    expect(auto(_item('2026-12-11', time: '20:46')), isNull);
    expect(auto(_item('2026-12-11', time: '16:16')), isNull);
    expect(auto(_item('2026-12-11')), isNull);
    expect(auto(_item('2026-11-13'), text: '2026-11-13'), isNull);
    // Too far, not a day, no date, not an event of a screenshot.
    expect(auto(_item('2036-12-28')), isNull);
    expect(auto(_item('2027-02-31')), isNull);
    expect(auto(_item(null)), isNull);
    expect(auto(_item('2026-12-28', kind: 'task')), isNull);
    expect(auto(_item('2026-12-28', source: 'audio')), isNull);
    expect(
      automaticEventDate(_item('2026-12-28'), captured: null, text: ''),
      isNull,
    );
  });

  test('a date without a year means the next one, not a past one', () {
    expect(auto(_item('2026-01-06'), text: '6th Jan'), '2027-01-06');
    expect(auto(_item('2026-01-06'), text: '6 Jan 2026'), isNull);
    // Yesterday's feast day is not next year's.
    expect(auto(_item('2026-12-10'), text: '10 de dezembro'), isNull);
    expect(auto(_item('2024-02-29'), text: '29 Feb'), isNull);
  });

  test('the same event is recognised whatever its spelling', () {
    final event = screenshotEvent(
      _item('2026-12-28', time: '20:30'),
      date: '2026-12-28',
      from: 'a',
    );
    expect(sameEvent(event, 'CONCERT!', '2026-12-28', '20:30'), isTrue);
    expect(sameEvent(event, 'Concert', '2026-12-28', null), isTrue);
    expect(sameEvent(event, 'Concert', '2026-12-28', '18:00'), isFalse);
    expect(sameEvent(event, 'Concert', '2026-12-29', '20:30'), isFalse);
    expect(sameEvent(event, 'Dinner', '2026-12-28', '20:30'), isFalse);
  });

  NoteRef note(FeedEvent event) => NoteRef(
    id: event.id,
    path: event.path,
    title: event.title,
    kind: 'event',
    date: event.date,
    outgoingLinks: const [],
    properties: event.properties,
  );
  VaultIndex index(List<NoteRef> notes) => VaultIndex(
    notesByPath: {for (final n in notes) n.path: n},
    backlinksByTarget: const {},
  );

  test('Incoming lists a found event on the day of its screenshot', () {
    final found = note(
      screenshotEvent(
        _item('2026-12-28', time: '20:30'),
        date: '2026-12-28',
        from: 'a',
        foundOn: '2026-12-11',
      ),
    );
    final accepted = note(
      screenshotEvent(_item('2026-12-28'), date: '2026-12-28', from: 'a'),
    );
    expect(incomingOnDay(index([found]), '2026-12-11'), [found]);
    expect(incomingOnDay(index([found]), '2026-12-28'), isEmpty);
    expect(incomingOnDay(index([accepted]), '2026-12-28'), isEmpty);
  });

  test('Today gets events kept as notes, without cancelled classes', () {
    final event = note(
      screenshotEvent(
        _item('2026-12-28', time: '20:30'),
        date: '2026-12-28',
        from: 'a',
      ),
    );
    final cancelled = NoteRef(
      id: 'c',
      path: 'events/2026/12/c.typ',
      title: 'Class',
      kind: 'event',
      date: '2026-12-28',
      outgoingLinks: const [],
      properties: const {'source_status': 'cancelled'},
    );
    CalendarItem entry(NoteRef n) => CalendarItem(
      date: n.date!,
      kind: CalendarItemKind.dateRef,
      title: n.title,
      notePath: n.path,
    );
    final calendar = [entry(event), entry(event), entry(cancelled)];
    final items = noteEvents(calendar, index([event, cancelled]), const []);
    expect(items.map((i) => i.title), ['Concert']);
    expect(items.single.start, '2026-12-28T20:30');
    expect(
      noteEvents(calendar, index([event]), [
        FeedEvent('shot-a-0', 'Concert', '2026-12-28', const {}),
      ]),
      isEmpty,
    );
  });
}
