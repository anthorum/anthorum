import 'dart:convert';
import 'dart:io';
import 'package:intl/intl.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:crypto/crypto.dart';
import 'package:rrule/rrule.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:anthorum_core/values.dart' show foldAccents;
import 'package:anthorum_core/models.dart';
import 'windows_time_zones.dart';

/// A blank URL turns the feed off; anything else must be an https URL.
bool isValidFeedUrl(String url) {
  if (url.isEmpty) return true;
  final uri = Uri.tryParse(url);
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
}

class FeedEvent {
  FeedEvent(this.id, this.title, this.date, this.properties);
  final String id, title, date;
  final Map<String, Object?> properties;
  late final String path =
      'events/${date.substring(0, 4)}/${date.substring(5, 7)}/${Uri.encodeComponent(id)}.typ';
  String get label {
    String time(Object? value) {
      final text = value?.toString() ?? '';
      return text.contains('T') ? text.split('T').last.substring(0, 5) : text;
    }

    return '$title · ${time(properties['start'])}–${time(properties['end'])}${properties['rooms'] == '' ? '' : ' · ${properties['rooms']}'}';
  }

  CalendarItem get item => CalendarItem(
    date: date,
    start: properties['start']?.toString(),
    kind: CalendarItemKind.dateRef,
    title: label,
    notePath: path,
  );
}

/// `event_type` of an event written by hand (Library > Calendar > New event).
const kOwnEventType = 'own';

String materializedEventLabel(NoteRef note) {
  if (const {
    'screenshot',
    kOwnEventType,
  }.contains(note.properties['event_type'])) {
    return note.title;
  }
  if (note.properties['event_type'] != 'consultation') {
    return '${note.title} · ${note.properties['source_status'] ?? 'current'}';
  }
  String time(Object? value) {
    final text = value?.toString() ?? '';
    final parsed = DateTime.tryParse(text);
    if (parsed == null) return text;
    final local = parsed.toLocal();
    return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  return [
    note.title,
    'Consultation',
    if (note.properties['start'] != null)
      '${time(note.properties['start'])}${note.properties['end'] == null ? '' : '–${time(note.properties['end'])}'}',
    if (note.properties['student'] != null) '${note.properties['student']}',
    if (note.properties['status'] != null) '${note.properties['status']}',
  ].join(' · ');
}

List<FeedEvent> parseTimetable(
  String body, {
  String group = '',
  String programme = '',
  String degree = '',
}) {
  String value(Object? v) => v is List ? v.join(', ') : v?.toString() ?? '';
  bool includes(Object? v, String filter) =>
      filter.isEmpty ||
      (v is List ? v.map((e) => e.toString()).contains(filter) : v == filter);
  return [
    for (final row in jsonDecode(body) as List)
      if (includes(row['groups'], group) &&
          includes(row['programmes'], programme) &&
          includes(row['degrees'], degree))
        FeedEvent(
          sha1
              .convert(
                utf8.encode(
                  '${row['date']}|${row['start']}|${row['course']}|$group',
                ),
              )
              .toString()
              .substring(0, 16),
          row['course'] as String,
          row['date'] as String,
          {
            'event_type': 'class',
            'start': row['start'],
            'end': row['end'],
            'course': row['course'],
            'teachers': value(row['teachers']),
            'rooms': value(row['rooms']),
            'source_status': 'current',
          },
        ),
  ];
}

/// A date or time as an ICS line holds it: the clock on the wall, and the zone
/// of that clock. Without a [zone] it is the time of wherever the reader is.
class _IcsTime {
  const _IcsTime(this.wall, this.zone, {this.dayOnly = false});

  factory _IcsTime.parse(String raw, String? zoneName) {
    final match = RegExp(
      r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2}))?(Z)?$',
    ).firstMatch(raw.trim());
    if (match == null) throw FormatException('Invalid ICS date', raw);
    final parts = [for (var i = 1; i <= 6; i++) int.parse(match[i] ?? '0')];
    return _IcsTime(
      DateTime.utc(parts[0], parts[1], parts[2], parts[3], parts[4], parts[5]),
      match[7] != null ? tz.UTC : _zone(zoneName),
      dayOnly: match[4] == null,
    );
  }

  /// Marked as UTC, which is how the rrule package takes wall clock times.
  final DateTime wall;
  final tz.Location? zone;
  final bool dayOnly;

  /// A zone nobody knows reads as local time: the event stays in the calendar.
  static tz.Location? _zone(String? name) {
    if (name == null) return null;
    return tz.timeZoneDatabase.locations[windowsTimeZones[name] ?? name];
  }

  _IcsTime at(DateTime wall) => _IcsTime(wall, zone, dayOnly: dayOnly);

  DateTime get local {
    final zone = this.zone;
    if (zone == null) return wall.copyWith(isUtc: false);
    return DateTime.fromMillisecondsSinceEpoch(
      _in(zone).millisecondsSinceEpoch,
    );
  }

  tz.TZDateTime _in(tz.Location zone) => tz.TZDateTime(
    zone,
    wall.year,
    wall.month,
    wall.day,
    wall.hour,
    wall.minute,
    wall.second,
  );

  /// The same on every device, whatever its own time zone.
  String get key {
    final zone = this.zone;
    final time = zone == null || dayOnly ? wall : _in(zone).toUtc();
    final text = time
        .toIso8601String()
        .substring(0, 19)
        .replaceAll(RegExp('[-:]'), '');
    if (dayOnly) return text.substring(0, 8);
    return zone == null ? text : '${text}Z';
  }

  String get day => wall.toIso8601String().substring(0, 10).replaceAll('-', '');
}

const _weekDays = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

/// One VEVENT: its own lines, without those of the alarms inside it.
class _IcsEvent {
  final fields = <String, String>{};
  final zones = <String, String>{};
  final skipped = <_IcsTime>[];

  void read(String line) {
    final match = RegExp(
      r'^([^:;"]+)((?:[^:"]|"[^"]*")*):(.*)$',
      dotAll: true,
    ).firstMatch(line);
    if (match == null) return;
    final key = match[1]!.toUpperCase();
    final zone = RegExp(
      r';TZID=(?:"([^"]*)"|([^;]*))',
      caseSensitive: false,
    ).firstMatch(match[2]!);
    final zoneName = zone?[1] ?? zone?[2];
    if (key == 'EXDATE') {
      for (final value in match[3]!.split(',')) {
        try {
          skipped.add(_IcsTime.parse(value, zoneName));
        } on FormatException {
          continue;
        }
      }
      return;
    }
    fields[key] = match[3]!.replaceAllMapped(
      RegExp(r'\\([nN,;\\])'),
      (escape) => switch (escape[1]!) {
        'n' || 'N' => '\n',
        final char => char,
      },
    );
    if (zoneName != null) zones[key] = zoneName;
  }

  _IcsTime? time(String key) => switch (fields[key]) {
    final value? => _IcsTime.parse(value, zones[key]),
    null => null,
  };

  bool get complete =>
      fields['UID'] != null &&
      fields['DTSTART'] != null &&
      fields['SUMMARY'] != null;

  FeedEvent event(String id, _IcsTime start, _IcsTime end) => FeedEvent(
    id,
    fields['SUMMARY']!,
    start.local.toIso8601String().substring(0, 10),
    {
      'event_type': 'lab',
      'start': start.local.toIso8601String(),
      'end': end.local.toIso8601String(),
      'course': '',
      'teachers': '',
      'rooms': fields['LOCATION'] ?? '',
      'description': fields['DESCRIPTION'] ?? '',
      'source_status': 'current',
    },
  );

  /// The starts of a repeating event between [from] and [until], and always
  /// the first one. One start when it doesn't repeat, or repeats by a rule
  /// that can't be read or that runs more than once a day.
  Iterable<_IcsTime> starts(_IcsTime first, DateTime from, DateTime until) {
    final text = fields['RRULE'];
    if (text == null) return [first];
    final walls = {first.wall};
    try {
      // The library reads rules whose week starts on Monday only.
      final weekStart = RegExp(
        r'(?:^|;)WKST=(\w\w)',
        caseSensitive: false,
      ).firstMatch(text)?[1]?.toUpperCase();
      var rule = RecurrenceRule.fromString(
        'RRULE:${text.replaceAll(RegExp(r';?WKST=\w*', caseSensitive: false), '')}',
      );
      // Every 0 days would never end.
      if (rule.frequency > Frequency.daily || rule.interval == 0) {
        return [first];
      }
      if (RegExp('UNTIL=([^;]+)').firstMatch(text)?[1] case final raw?) {
        rule = rule.copyWith(until: _last(_IcsTime.parse(raw, null), first));
      }
      // Where the week starts decides only which weeks "every second week"
      // takes. The rule is counted on days moved so that this day is a Monday,
      // and its dates are moved back.
      final day = _weekDays.indexOf(weekStart ?? 'MO');
      final moved =
          day > 0 &&
              rule.frequency == Frequency.weekly &&
              rule.actualInterval > 1
          ? Duration(days: 7 - day)
          : Duration.zero;
      // A moved day can be in another month: these are taken out below.
      final months = moved > Duration.zero ? rule.byMonths : const <int>[];
      if (moved > Duration.zero) {
        rule = rule.copyWith(
          byMonths: const [],
          until: rule.until?.add(moved),
          byWeekDays: [
            for (final entry in rule.byWeekDays)
              ByWeekDayEntry((entry.day - 1 + moved.inDays) % 7 + 1),
          ],
        );
      }
      if (months.isNotEmpty) {
        // The count is of the dates in these months.
        final count = rule.count;
        final dates =
            RecurrenceRule(
                  frequency: rule.frequency,
                  interval: rule.interval,
                  until: rule.until,
                  byWeekDays: rule.byWeekDays,
                )
                .getInstances(
                  start: first.wall.add(moved),
                  before: until.add(moved),
                )
                .map((wall) => wall.subtract(moved))
                .where((wall) => months.contains(wall.month));
        walls.addAll(
          (count == null ? dates : dates.take(count)).where(
            (wall) => !wall.isBefore(from),
          ),
        );
        return walls.map(first.at);
      }
      walls.addAll(
        rule
            .getInstances(
              start: first.wall.add(moved),
              after: (from.isAfter(first.wall) ? from : first.wall).add(moved),
              includeAfter: true,
              before: until.add(moved),
            )
            .map((wall) => wall.subtract(moved)),
      );
    } catch (_) {
      // The library throws more than FormatException at a broken rule, and one
      // broken event must not take the whole calendar away.
      return [first];
    }
    return walls.map(first.at);
  }

  /// The end of a repeat on the clock of its [first] event.
  static DateTime _last(_IcsTime until, _IcsTime first) {
    if (until.dayOnly) {
      return until.wall.add(
        const Duration(hours: 23, minutes: 59, seconds: 59),
      );
    }
    final zone = first.zone;
    if (until.zone == null || zone == null) return until.wall;
    final wall = tz.TZDateTime.from(until.wall, zone);
    return DateTime.utc(
      wall.year,
      wall.month,
      wall.day,
      wall.hour,
      wall.minute,
      wall.second,
    );
  }
}

/// The events of an ICS calendar. A repeating event is one event per date,
/// from three months before [now] to a year after it. Its first date keeps the
/// plain id, so a note already made of it stays its note.
List<FeedEvent> parseIcsCalendar(
  String body, {
  String idPrefix = '',
  DateTime? now,
}) {
  if (!body.contains('BEGIN:VCALENDAR') && !body.contains('BEGIN:VEVENT')) {
    throw const FormatException('Invalid ICS calendar');
  }
  tzdata.initializeTimeZones();
  final today = now ?? DateTime.now();
  final from = DateTime.utc(today.year, today.month - 3, today.day);
  final until = DateTime.utc(today.year + 1, today.month, today.day);

  final read = <_IcsEvent>[];
  _IcsEvent? current;
  var inner = 0;
  for (final line
      in body
          .replaceAll('\r\n', '\n')
          .replaceAll(RegExp(r'\n[ \t]'), '')
          .split('\n')) {
    final mark = line.trimRight();
    if (mark == 'BEGIN:VEVENT') {
      current = _IcsEvent();
      inner = 0;
    } else if (current == null) {
      continue;
    } else if (mark == 'END:VEVENT') {
      read.add(current);
      current = null;
    } else if (mark.startsWith('BEGIN:')) {
      inner++;
    } else if (mark.startsWith('END:')) {
      inner--;
    } else if (inner == 0) {
      current.read(line);
    }
  }

  // One date of a repeating event that was moved or cancelled by itself.
  final moved = <String, Set<String>>{};
  for (final event in read) {
    if (event.fields['UID'] == null) continue;
    try {
      if (event.time('RECURRENCE-ID') case final date?) {
        (moved[event.fields['UID']!] ??= {}).add(date.key);
      }
    } on FormatException {
      continue;
    }
  }
  final firsts = <String, String>{};
  final result = <FeedEvent>[];
  var broken = 0;
  // The repeating events first: a moved date asks which date was the first.
  for (final single in [false, true]) {
    for (final event in read) {
      if (event.fields.containsKey('RECURRENCE-ID') != single) continue;
      try {
        if (!event.complete) throw const FormatException('Incomplete VEVENT');
        final uid = event.fields['UID']!;
        final start = event.time('DTSTART')!;
        final end = event.time('DTEND') ?? start;
        if (single) {
          if (event.fields['STATUS']?.toUpperCase() == 'CANCELLED') continue;
          final date = event.time('RECURRENCE-ID')!.key;
          final id = firsts[uid] == date ? uid : '$uid@$date';
          result.add(event.event('$idPrefix$id', start, end));
          continue;
        }
        firsts[uid] = start.key;
        final length = start.zone == end.zone
            ? end.wall.difference(start.wall)
            : end.local.difference(start.local);
        final skipped = {for (final date in event.skipped) date.key};
        for (final date in event.starts(start, from, until)) {
          if (skipped.contains(date.key) ||
              skipped.contains(date.day) ||
              (moved[uid]?.contains(date.key) ?? false)) {
            continue;
          }
          result.add(
            event.event(
              date.wall == start.wall
                  ? '$idPrefix$uid'
                  : '$idPrefix$uid@${date.key}',
              date,
              date.at(date.wall.add(length)),
            ),
          );
        }
      } on FormatException {
        broken++;
      }
    }
  }
  // One bad event is left out; a calendar with nothing else says so.
  if (broken > 0 && broken == read.length) {
    throw const FormatException('Incomplete VEVENT');
  }
  return result;
}

Future<String> fetchCalendarBody(String url) async {
  final uri = Uri.parse(url);
  if (uri.scheme != 'https' || uri.host.isEmpty) {
    throw const FormatException('Calendar URL must use HTTPS');
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 20));
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw HttpException('Calendar HTTP ${response.statusCode}');
    }
    return await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 20));
  } finally {
    client.close(force: true);
  }
}

/// Nearby virtual events, with the edited day first and future dates next.
List<FeedEvent> searchFeedEvents(
  Iterable<FeedEvent> events,
  String query, {
  required DateTime today,
  String? editedDay,
}) {
  initializeDateFormatting('en');
  final day = DateTime(today.year, today.month, today.day);
  final from = DateTime(day.year, day.month, day.day - 7);
  final until = DateTime(day.year, day.month, day.day + 14);
  final words = foldAccents(
    query.trim(),
  ).split(RegExp(r'\s+')).where((s) => s.isNotEmpty);
  final matches = events.where((event) {
    final date = DateTime.tryParse(event.date);
    if (date == null || date.isBefore(from) || date.isAfter(until)) {
      return false;
    }
    final text = foldAccents(
      '${event.title} ${event.properties['course'] ?? ''} ${event.properties['event_type'] ?? ''} ${event.date} ${DateFormat('d MMMM', 'en').format(date)}',
    );
    return words.every(text.contains);
  }).toList();
  int tier(FeedEvent e) => e.date == editedDay
      ? 0
      : DateTime.parse(e.date).isBefore(day)
      ? 2
      : 1;
  matches.sort((a, b) {
    final byTier = tier(a).compareTo(tier(b));
    if (byTier != 0) return byTier;
    final byDate = tier(a) == 2
        ? b.date.compareTo(a.date)
        : a.date.compareTo(b.date);
    return byDate != 0
        ? byDate
        : (a.properties['start']?.toString() ?? '').compareTo(
            b.properties['start']?.toString() ?? '',
          );
  });
  return matches;
}

/// A Google Calendar "create event" link for an event note, prefilled with its
/// title, time and place. Opens the Google Calendar app or web page; the user
/// saves it there. A start without an end lasts one hour; no start is all-day.
/// Null when the note has no date.
// ponytail: local wall-clock times, no `ctz`; Google reads them in the
// user's calendar time zone, which is right for events seen on this phone.
String? googleCalendarTemplateUrl(NoteRef note) {
  final date = DateTime.tryParse(note.date ?? '');
  if (date == null) return null;
  String two(int n) => n.toString().padLeft(2, '0');
  String day(DateTime d) => '${d.year}${two(d.month)}${two(d.day)}';
  String stamp(DateTime d) =>
      '${day(d)}T${two(d.hour)}${two(d.minute)}${two(d.second)}';
  final start = DateTime.tryParse(
    note.properties['start']?.toString() ?? '',
  )?.toLocal();
  final String dates;
  if (start == null) {
    dates = '${day(date)}/${day(date.add(const Duration(days: 1)))}';
  } else {
    final end =
        DateTime.tryParse(
          note.properties['end']?.toString() ?? '',
        )?.toLocal() ??
        start.add(const Duration(hours: 1));
    dates = '${stamp(start)}/${stamp(end)}';
  }
  final place = note.properties['place'] ?? note.properties['address'];
  return Uri.https('calendar.google.com', '/calendar/render', {
    'action': 'TEMPLATE',
    'text': note.title,
    'dates': dates,
    if (place != null && '$place'.trim().isNotEmpty) 'location': '$place',
  }).toString();
}
