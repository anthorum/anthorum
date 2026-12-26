// The events that Today and the Journal show, worked out once for each change.

import 'calendar_feeds.dart' show FeedEvent;
import 'index_views.dart';
import 'package:anthorum_core/models.dart';
import 'screenshot_events.dart' show noteEvents;

/// The calendar without the daily pages.
List<CalendarItem> journalEvents(
  VaultIndex? index,
  List<CalendarItem> calendar,
) {
  List<CalendarItem> make() => [
    for (final item in calendar)
      if (item.kind != CalendarItemKind.daily) item,
  ];
  return index?.view('journal events', make, on: calendar) ?? make();
}

/// Feeds, events in notes and those of extensions ([outside], which may answer
/// something new when [outsideRevision] is another) for the Today page of [day].
List<CalendarItem> todayEvents(
  VaultIndex? index,
  List<CalendarItem> calendar,
  List<FeedEvent> feeds,
  List<CalendarItem> Function(String day) outside,
  int outsideRevision,
  String day,
) {
  List<CalendarItem> make() => [
    for (final event in feeds)
      CalendarItem(
        date: event.date,
        start: event.properties['start']?.toString(),
        end: event.properties['end']?.toString(),
        detail: event.properties['rooms']?.toString(),
        source: 'ics',
        kind: CalendarItemKind.dateRef,
        title: event.title,
        notePath: event.path,
      ),
    ...noteEvents(calendar, index, feeds),
    ...outside(day),
  ];
  return index?.view(
        'today events',
        make,
        on: (calendar, feeds, outsideRevision, day),
      ) ??
      make();
}
