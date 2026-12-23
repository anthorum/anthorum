import 'dart:convert';
import 'dart:io';
import 'package:intl/intl.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:crypto/crypto.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'editor_autocomplete.dart' show foldAccents;
import 'models.dart';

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
  String get path =>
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

List<FeedEvent> parseIcsCalendar(String body, {String idPrefix = ''}) {
  if (!body.contains('BEGIN:VCALENDAR') && !body.contains('BEGIN:VEVENT')) {
    throw const FormatException('Invalid ICS calendar');
  }
  tzdata.initializeTimeZones();
  final result = <FeedEvent>[];
  var fields = <String, String>{};
  var zones = <String, String>{};
  DateTime instant(String key) {
    final raw = fields[key]!;
    final match = RegExp(
      r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2}))?(Z)?$',
    ).firstMatch(raw);
    if (match == null) throw FormatException('Invalid ICS date', raw);
    final parts = [for (var i = 1; i <= 6; i++) int.parse(match[i] ?? '0')];
    if (match[7] != null) {
      return DateTime.utc(
        parts[0],
        parts[1],
        parts[2],
        parts[3],
        parts[4],
        parts[5],
      ).toLocal();
    }
    final zone = zones[key];
    if (zone != null) {
      return tz.TZDateTime(
        tz.getLocation(zone),
        parts[0],
        parts[1],
        parts[2],
        parts[3],
        parts[4],
        parts[5],
      ).toLocal();
    }
    return DateTime(parts[0], parts[1], parts[2], parts[3], parts[4], parts[5]);
  }

  for (final line
      in body
          .replaceAll('\r\n', '\n')
          .replaceAll(RegExp(r'\n[ \t]'), '')
          .split('\n')) {
    if (line == 'BEGIN:VEVENT') {
      fields = {};
      zones = {};
      continue;
    }
    if (line == 'END:VEVENT') {
      if (fields['UID'] == null ||
          fields['DTSTART'] == null ||
          fields['SUMMARY'] == null) {
        throw const FormatException('Incomplete VEVENT');
      }
      final start = instant('DTSTART');
      final end = fields.containsKey('DTEND') ? instant('DTEND') : start;
      result.add(
        FeedEvent(
          '$idPrefix${fields['UID']!}',
          fields['SUMMARY']!,
          start.toIso8601String().substring(0, 10),
          {
            'event_type': 'lab',
            'start': start.toIso8601String(),
            'end': end.toIso8601String(),
            'course': '',
            'teachers': '',
            'rooms': fields['LOCATION'] ?? '',
            'description': fields['DESCRIPTION'] ?? '',
            'source_status': 'current',
          },
        ),
      );
      continue;
    }
    final colon = line.indexOf(':');
    if (colon < 0) continue;
    final key = line.substring(0, colon).split(';').first;
    fields[key] = line
        .substring(colon + 1)
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\N', '\n')
        .replaceAll(r'\,', ',')
        .replaceAll(r'\;', ';')
        .replaceAll(r'\\', '\\');
    final zone = RegExp(
      r';TZID="?([^;":]+)',
    ).firstMatch(line.substring(0, colon));
    if (zone != null) zones[key] = zone[1]!;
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
