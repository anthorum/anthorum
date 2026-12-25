import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'models.dart';
import 'scanner.dart' show normalizeTag, scanNote, tasksInSource;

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
/// [paths] receives the pages the text takes something from.
String exportIcsCalendar(
  VaultIndex index, {
  required DateTime now,
  String name = 'Anthorum',
  Set<String> feedPaths = const {},
  int keepDays = 30,
  Set<String>? paths,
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
    var begin = DateTime.tryParse(start);
    // A year past 9998, such as a "someday" date, has no room in the file.
    if (begin == null || begin.year < 1 || begin.year > 9998) return;
    if (title.trim().isEmpty) return;
    final timed = start.contains('T');
    // A repeat with a time would move by an hour when the clocks change (times
    // are written in UTC), so it goes out as its next date only.
    final rule = timed ? null : _rule(repeat);
    if (timed) begin = _nextDate(begin, _rule(repeat), now);
    if (rule == null && _day(begin.toLocal()).compareTo(from) < 0) return;
    paths?.add(path);
    // Two pages can carry the same id; the path then tells them apart, and a
    // count two tasks of one page.
    var uid = _hash(key);
    for (var n = 1; !ids.add(uid); n++) {
      uid = _hash(n == 1 ? '$key|$path' : '$key|$path|$n');
    }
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

  // `ext/` holds what other sources own, such as a mounted repository. A page
  // the index does not know yet may be private: it waits for the scan.
  bool hidden(String path) {
    final note = index.notesByPath[path];
    return note == null || path.startsWith('ext/') || _private(note.tags);
  }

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
        _private(task.tags) ||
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

/// A task's tags are as written, so `#Private` counts too.
bool _private(List<String> tags) => tags.any(
  (tag) => normalizeTag(tag.replaceFirst(RegExp(r'^\s*#'), '')) == 'private',
);

/// [exportIcsCalendar] with the pages as they are now: [index] still shows a
/// page as public until the scan after it was tagged `private`. [read] gives a
/// page's text, or null when it is gone, which leaves the page out. An error of
/// [read] ends the export, since nobody then knows what the page says.
Future<String> exportIcsCalendarNow(
  VaultIndex index, {
  required DateTime now,
  required Future<String?> Function(String path) read,
  Set<String> feedPaths = const {},
  Map<String, String> synonyms = const {},
}) async {
  final paths = <String>{};
  final text = exportIcsCalendar(
    index,
    now: now,
    feedPaths: feedPaths,
    paths: paths,
  );
  final pages = <String>{};
  final tasks = <(String, String)>{};
  // Reading a page for its tags is slow, and most pages say none of these
  // words. An escaped letter could spell one, so those pages are read too.
  final words = {
    'private',
    r'\u{',
    for (final MapEntry(:key, :value) in synonyms.entries)
      if (normalizeTag(value) == 'private') ...key.split('-'),
  };
  for (final path in paths) {
    final source = await read(path);
    if (source != null) {
      final text = source.toLowerCase();
      if (!words.any(text.contains)) continue;
    }
    if (source == null ||
        _private(scanNote(path, source, synonyms: synonyms).tags)) {
      pages.add(path);
      continue;
    }
    for (final task in tasksInSource(path, source)) {
      if (_private(task.tags)) {
        tasks
          ..add((path, task.id))
          ..add((path, task.text));
      }
    }
  }
  if (pages.isEmpty && tasks.isEmpty) return text;
  return exportIcsCalendar(
    VaultIndex(
      notesByPath: {
        for (final MapEntry(:key, :value) in index.notesByPath.entries)
          if (!pages.contains(key)) key: value,
      },
      backlinksByTarget: const {},
      tasks: [
        for (final task in index.tasks)
          if (!tasks.contains((task.notePath, task.id)) &&
              !tasks.contains((task.notePath, task.text)))
            task,
      ],
    ),
    now: now,
    feedPaths: feedPaths,
  );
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
  // One rule a calendar cannot read can make it refuse the whole file.
  if (!RegExp(
    r'^FREQ=(DAILY|WEEKLY|MONTHLY|YEARLY)(;((INTERVAL|COUNT)=[1-9]\d*|'
    r'UNTIL=\d{8}(T\d{6}Z?)?|(BY[A-Z]+|WKST)=[A-Z0-9,+-]+))*$',
  ).hasMatch(rule)) {
    return null;
  }
  // A whole-day event ends its repeat on a day, not at a time.
  return rule.replaceAllMapped(
    RegExp(r'(UNTIL=\d{8})T\d{6}Z?'),
    (match) => match[1]!,
  );
}

/// The first date of a timed repeat on or after today; its last one when it
/// has ended. A rule with a part not read here keeps [first].
DateTime _nextDate(DateTime first, String? rule, DateTime now) {
  if (rule == null) return first;
  final parts = {
    for (final part in rule.split(';'))
      part.split('=').first: part.split('=').last,
  };
  const known = {
    'FREQ',
    'INTERVAL',
    'COUNT',
    'UNTIL',
    'BYDAY',
    'BYMONTHDAY',
    'BYMONTH',
    'WKST',
  };
  const names = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
  final frequency = parts['FREQ'];
  final every = int.parse(parts['INTERVAL'] ?? '1');
  final count = int.tryParse(parts['COUNT'] ?? '');
  final until = parts['UNTIL'];
  final days = parts['BYDAY']?.split(',').toSet();
  final months = parts['BYMONTH']?.split(',').map(int.tryParse).toSet();
  final monthDays = parts['BYMONTHDAY']?.split(',').map(int.tryParse).toSet();
  if (!parts.keys.every(known.contains) ||
      (parts['WKST'] ?? 'MO') != 'MO' ||
      // "The second Monday" is not read here.
      !(days?.every(names.contains) ?? true) ||
      (frequency == 'YEARLY' && days != null)) {
    return first;
  }
  final local = first.toLocal();
  final today = DateTime(now.year, now.month, now.day);
  final start = DateTime.utc(local.year, local.month, local.day);
  final monday = start.subtract(Duration(days: start.weekday - 1));

  bool onDay(DateTime day) {
    final last = DateTime.utc(day.year, day.month + 1, 0).day;
    if (!(months?.contains(day.month) ?? true)) return false;
    if (!(days?.contains(names[day.weekday - 1]) ?? true)) return false;
    if (monthDays != null &&
        !monthDays.contains(day.day) &&
        !monthDays.contains(day.day - last - 1)) {
      return false;
    }
    final apart = (day.year - start.year) * 12 + day.month - start.month;
    return switch (frequency) {
      'DAILY' => day.difference(start).inDays % every == 0,
      'WEEKLY' =>
        day.difference(monday).inDays ~/ 7 % every == 0 &&
            (days != null || day.weekday == start.weekday),
      // A month without that day is skipped, as calendars do.
      'MONTHLY' =>
        apart % every == 0 &&
            (days != null || monthDays != null || day.day == start.day),
      _ =>
        (day.year - start.year) % every == 0 &&
            (months != null || day.month == start.month) &&
            (monthDays != null || day.day == start.day),
    };
  }

  var result = first;
  var seen = 0;
  // Far enough for a yearly 29 February or a daily task from decades ago.
  for (var i = 0; i < 40000; i++) {
    final day = start.add(Duration(days: i));
    if (!onDay(day)) continue;
    // The rule's end is a day by now, see [_rule].
    if (until != null && _day(day).compareTo(until) > 0) break;
    result = DateTime(day.year, day.month, day.day, local.hour, local.minute);
    if (!result.isBefore(today)) break;
    if (++seen == count) break;
  }
  return result;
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
    // Other control characters are not allowed in the file.
    .replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]'), ' ')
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
