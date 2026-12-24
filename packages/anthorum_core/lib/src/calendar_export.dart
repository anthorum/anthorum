import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'models.dart';

/// The vault's own events and dated tasks as one iCalendar text (RFC 5545),
/// for calendars such as Google Calendar and Outlook.
///
/// Tasks go out as events: Google Calendar leaves out `VTODO`. Only what a
/// calendar shows is written: title, date, time and place, never note text,
/// paths or people. Left out: finished tasks, anything on a page tagged
/// `private` or itself tagged so, consultations (they name a student), events
/// that came from another calendar, and what ended more than [keepDays] ago.
///
/// The same vault gives the same text, so a caller can skip an unchanged file.
String exportIcsCalendar(
  VaultIndex index, {
  required DateTime now,
  String name = 'Anthorum',
  Set<String> feedPaths = const {},
  int keepDays = 30,
}) {
  final from = _day(DateTime(now.year, now.month, now.day - keepDays));
  final out = <String>[
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//Anthorum//Calendar//EN',
    'CALSCALE:GREGORIAN',
    'METHOD:PUBLISH',
    'X-WR-CALNAME:${_escape(name)}',
  ];
  final ids = <String>{};

  void add({
    required String key,
    required String path,
    required String title,
    required String start,
    String? end,
    String? place,
    String? repeat,
    required Duration length,
    bool task = false,
  }) {
    final begin = DateTime.tryParse(start);
    if (begin == null || title.trim().isEmpty) return;
    final timed = start.contains('T');
    // A repeat with a time would move by an hour when the clocks change (times
    // are written in UTC), so it goes out as its next date only.
    final rule = timed ? null : _rule(repeat);
    if (rule == null && _day(begin.toLocal()).compareTo(from) < 0) return;
    // Two pages can carry the same id; the path then tells them apart.
    var uid = _hash(key);
    if (!ids.add(uid)) ids.add(uid = _hash('$key|$path'));
    final changed = DateTime.fromMillisecondsSinceEpoch(
      index.notesByPath[path]?.modifiedMillis ?? 0,
    );
    out.addAll([
      'BEGIN:VEVENT',
      'UID:$uid@anthorum',
      'DTSTAMP:${_utc(changed)}',
    ]);
    if (timed) {
      final parsed = DateTime.tryParse(end ?? '');
      final until = parsed != null && parsed.isAfter(begin)
          ? parsed
          : begin.add(length);
      out.addAll(['DTSTART:${_utc(begin)}', 'DTEND:${_utc(until)}']);
    } else {
      out.addAll([
        'DTSTART;VALUE=DATE:${_day(begin)}',
        'DTEND;VALUE=DATE:'
            '${_day(DateTime(begin.year, begin.month, begin.day + 1))}',
      ]);
    }
    out.add('SUMMARY:${_escape(title.trim())}');
    if (place != null && place.trim().isNotEmpty) {
      out.add('LOCATION:${_escape(place.trim())}');
    }
    if (rule != null) out.add('RRULE:$rule');
    // A task does not make the day look busy.
    if (task) out.add('TRANSP:TRANSPARENT');
    out.add('END:VEVENT');
  }

  // `ext/` holds what other sources own, such as a mounted repository.
  bool hidden(String path) =>
      path.startsWith('ext/') ||
      (index.notesByPath[path]?.tags.contains('private') ?? false);

  for (final note in index.notes) {
    final properties = note.properties;
    if (note.kind != 'event' ||
        note.date == null ||
        hidden(note.path) ||
        feedPaths.contains(note.path) ||
        properties['source_status'] != null ||
        properties['event_type'] == 'consultation') {
      continue;
    }
    add(
      key: 'event|${note.id}',
      path: note.path,
      title: note.title,
      start: _moment(note.date!, properties['start']) ?? note.date!,
      end: _moment(note.date!, properties['end']),
      place: (properties['place'] ?? properties['address'])?.toString(),
      length: const Duration(hours: 1),
    );
  }
  final tasks = [
    ...index.tasks,
  ]..sort((a, b) => '${a.notePath}|${a.id}'.compareTo('${b.notePath}|${b.id}'));
  for (final task in tasks) {
    final date = task.due ?? task.scheduled;
    if (date == null ||
        task.status == 'done' ||
        task.status == 'cancelled' ||
        task.tags.contains('private') ||
        hidden(task.notePath)) {
      continue;
    }
    add(
      key: 'task|${task.id}',
      path: task.notePath,
      title: task.text,
      start: date,
      repeat: task.recurrence,
      length: const Duration(minutes: 30),
      task: true,
    );
  }
  out.add('END:VCALENDAR');
  return '${out.map(_fold).join('\r\n')}\r\n';
}

/// [value] is `HH:MM` on [date], or a full date and time.
String? _moment(String date, Object? value) {
  final text = value?.toString().trim() ?? '';
  if (RegExp(r'^\d{1,2}:\d{2}').hasMatch(text)) {
    return '${date.split('T').first}T${text.padLeft(5, '0')}';
  }
  return text.contains('T') && DateTime.tryParse(text) != null ? text : null;
}

String? _rule(String? repeat) {
  final rule = repeat?.trim().replaceFirst(RegExp(r'^RRULE:'), '') ?? '';
  return RegExp(r'^FREQ=[A-Z]+(;[A-Z]+=[A-Z0-9,+-]+)*$').hasMatch(rule)
      ? rule
      : null;
}

String _hash(String key) =>
    sha1.convert(utf8.encode(key)).toString().substring(0, 24);

String _two(int n) => n.toString().padLeft(2, '0');

String _day(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}${_two(d.month)}${_two(d.day)}';

String _utc(DateTime value) {
  final d = value.toUtc();
  return '${_day(d)}T${_two(d.hour)}${_two(d.minute)}${_two(d.second)}Z';
}

String _escape(String text) => text
    .replaceAll('\\', r'\\')
    .replaceAll(';', r'\;')
    .replaceAll(',', r'\,')
    .replaceAll(RegExp(r'\r\n|\r|\n'), r'\n');

/// Lines hold at most 75 bytes; a longer one goes on after a space.
String _fold(String line) {
  final out = StringBuffer();
  var room = 75;
  for (final rune in line.runes) {
    final char = String.fromCharCode(rune);
    final size = utf8.encode(char).length;
    if (size > room) {
      out.write('\r\n ');
      room = 74;
    }
    out.write(char);
    room -= size;
  }
  return out.toString();
}
