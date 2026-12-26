import 'package:anthorum_core/anthorum_core.dart';

import 'calendar_feeds.dart';
import 'package:anthorum_core/models.dart';
import 'review_queue.dart';
import 'package:anthorum_ui/date_format.dart';

/// Property of an event the app added by itself: the day of the screenshot,
/// whose Incoming lists it.
const kEventFoundOn = 'found_on';

/// Property of such an event: the proposal it was made from.
const kEventProposal = 'proposal';

/// How far ahead a date may be before it is more likely misread than planned.
const _furthest = Duration(days: 730);

/// A year put on a date that shows none may move it at most this far ahead.
const _yearGuess = Duration(days: 180);

DateTime? _day(String? text) {
  final parsed = text == null ? null : DateTime.tryParse(text);
  // DateTime rolls 31 February over to March; such a date was misread.
  return parsed == null || isoDay(parsed) != text ? null : parsed;
}

/// The date [proposal] gets in the calendar when the app may add it without
/// asking, or null when the user decides.
///
/// Only what was still ahead when the screenshot was taken counts: the times
/// of chat messages, journal lines and past posts are not plans. A picture
/// that says "6 Jan" without a year means the next one, while the reader
/// tends to fill in the current year; [text] is the text of the screenshot.
String? automaticEventDate(
  AudioProposal proposal, {
  required DateTime? captured,
  required String text,
}) {
  var day = _day(proposal.date);
  if (proposal.source != 'screenshot' ||
      proposal.kind != 'agenda' ||
      captured == null ||
      day == null) {
    return null;
  }
  final shotDay = DateTime(captured.year, captured.month, captured.day);
  if (day.isBefore(shotDay) && !text.contains('${day.year}')) {
    final next = DateTime(day.year + 1, day.month, day.day);
    if (next.month != day.month ||
        next.isBefore(shotDay) ||
        next.difference(shotDay) > _yearGuess) {
      return null;
    }
    day = next;
  }
  if (day.difference(shotDay) > _furthest) return null;
  final date = isoDay(day);
  if (proposal.time case final time?) {
    final start = DateTime.tryParse('$date $time');
    return start != null && start.isAfter(captured) ? date : null;
  }
  // Without a time, "today" is as likely the date on the page as an event.
  return day.isAfter(shotDay) ? date : null;
}

/// The calendar entry for [proposal]. [foundOn] is set when the app adds it
/// by itself, so that day's Incoming shows it until the user keeps it.
FeedEvent screenshotEvent(
  AudioProposal proposal, {
  required String date,
  required String from,
  String? foundOn,
}) => FeedEvent(proposal.id.replaceAll(':', '-'), proposal.title, date, {
  'event_type': 'screenshot',
  if (proposal.time != null) 'start': '${date}T${proposal.time}',
  if (proposal.place != null) 'place': proposal.place,
  'from': from,
  if (foundOn != null) ...{
    'attention': 'new',
    kEventFoundOn: foundOn,
    kEventProposal: proposal.id,
  },
});

String _plain(String title) => title.toLowerCase().replaceAll(
  RegExp(r'[^\p{L}\p{N}]+', unicode: true),
  '',
);

String? _clock(Object? start) =>
    RegExp(r'(?:^|T)(\d{2}:\d{2})').firstMatch('${start ?? ''}')?.group(1);

/// Whether [event] is [other] again: the same title on the same day, at the
/// same time where both have one.
bool sameEvent(FeedEvent event, String title, String? date, Object? start) {
  if (event.date != date || _plain(event.title) != _plain(title)) return false;
  final mine = _clock(event.properties['start']);
  final theirs = _clock(start);
  return mine == null || theirs == null || mine == theirs;
}

/// Events kept as notes that no calendar feed carries, for Today. A class the
/// school cancelled stays out.
List<CalendarItem> noteEvents(
  Iterable<CalendarItem> calendar,
  VaultIndex? index,
  Iterable<FeedEvent> feedEvents,
) {
  final feeds = {for (final event in feedEvents) event.path};
  final seen = <String>{};
  return [
    for (final item in calendar)
      if (item.kind == CalendarItemKind.dateRef &&
          !feeds.contains(item.notePath))
        if (index?.notesByPath[item.notePath] case final note?
            when note.kind == 'event' &&
                note.date == item.date &&
                note.properties['source_status'] != 'cancelled' &&
                seen.add(note.path))
          CalendarItem(
            date: item.date,
            start: note.properties['start']?.toString(),
            end: note.properties['end']?.toString(),
            detail: (note.properties['place'] ?? note.properties['rooms'])
                ?.toString(),
            kind: CalendarItemKind.dateRef,
            title: note.title,
            notePath: note.path,
          ),
  ];
}
