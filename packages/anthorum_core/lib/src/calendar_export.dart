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
String exportIcsCalendar(
  VaultIndex index, {
  required DateTime now,
  String name = 'Anthorum',
  Set<String> feedPaths = const {},
  int keepDays = 30,
}) => _calendarText(
  index,
  _entries(index, now: now, feedPaths: feedPaths, keepDays: keepDays),
  name,
);

/// One event or task on its way to the calendar.
class _Entry {
  const _Entry({
    required this.key,
    required this.path,
    required this.title,
    required this.begin,
    required this.length,
    this.end,
    this.place,
    this.rule,
    this.timed = false,
    this.task,
  });

  final String key;
  final String path;
  final String title;
  final DateTime begin;
  final Duration length;
  final String? end;
  final String? place;
  final String? rule;
  final bool timed;
  final TaskRef? task;
}

List<_Entry> _entries(
  VaultIndex index, {
  required DateTime now,
  required Set<String> feedPaths,
  int keepDays = 30,
}) {
  final from = _day(DateTime(now.year, now.month, now.day - keepDays));
  final out = <_Entry>[];

  void add({
    required String key,
    required String path,
    required String title,
    required String start,
    String? end,
    String? place,
    String? repeat,
    required Duration length,
    TaskRef? task,
  }) {
    var begin = tryParseRealDate(start);
    // A year past 9998, such as a "someday" date, has no room in the file.
    if (begin == null || begin.year < 1 || begin.year > 9998) return;
    if (title.trim().isEmpty) return;
    final timed = start.contains('T');
    // A repeat with a time would move by an hour when the clocks change (times
    // are written in UTC), so it goes out as its next date only.
    final rule = timed ? null : _rule(repeat);
    if (timed) begin = _nextDate(begin, _rule(repeat), now);
    if (rule == null && _day(begin.toLocal()).compareTo(from) < 0) return;
    out.add(
      _Entry(
        key: key,
        path: path,
        title: title,
        begin: begin,
        length: length,
        end: end,
        place: place,
        rule: rule,
        timed: timed,
        task: task,
      ),
    );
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
    final date = task.dueDate ?? task.scheduledDate;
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
      task: task,
    );
  }
  return out;
}

String _calendarText(VaultIndex index, Iterable<_Entry> entries, String name) {
  final out = <String>[
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//Anthorum//Calendar//EN',
    'CALSCALE:GREGORIAN',
    'METHOD:PUBLISH',
    'X-WR-CALNAME:${_escape(name)}',
  ];
  final ids = <String>{};
  for (final entry in entries) {
    final _Entry(:path, :begin, :place, :rule) = entry;
    // Two pages can carry the same id; the path then tells them apart, and a
    // count two tasks of one page.
    var uid = _hash(entry.key);
    for (var n = 1; !ids.add(uid); n++) {
      uid = _hash(n == 1 ? '${entry.key}|$path' : '${entry.key}|$path|$n');
    }
    final changed = DateTime.fromMillisecondsSinceEpoch(
      index.notesByPath[path]?.modifiedMillis ?? 0,
    );
    out.addAll([
      'BEGIN:VEVENT',
      'UID:$uid@anthorum',
      'DTSTAMP:${_utc(changed)}',
    ]);
    if (entry.timed) {
      final parsed = DateTime.tryParse(entry.end ?? '');
      final until = parsed != null && parsed.isAfter(begin)
          ? parsed
          : begin.add(entry.length);
      out.addAll(['DTSTART:${_utc(begin)}', 'DTEND:${_utc(until)}']);
    } else {
      out.addAll([
        'DTSTART;VALUE=DATE:${_day(begin)}',
        'DTEND;VALUE=DATE:'
            '${_day(DateTime(begin.year, begin.month, begin.day + 1))}',
      ]);
    }
    out.add('SUMMARY:${_escape(entry.title.trim())}');
    if (place != null && place.trim().isNotEmpty) {
      out.add('LOCATION:${_escape(place.trim())}');
    }
    if (rule != null) out.add('RRULE:$rule');
    // A task does not make the day look busy.
    if (entry.task != null) out.add('TRANSP:TRANSPARENT');
    out.add('END:VEVENT');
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
  final entries = _entries(index, now: now, feedPaths: feedPaths);
  final paths = {for (final entry in entries) entry.path}.toList();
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
  void check(String path, String? source) {
    if (source != null) {
      final text = source.toLowerCase();
      if (!words.any(text.contains)) return;
    }
    if (source == null ||
        _private(scanNote(path, source, synonyms: synonyms).tags)) {
      pages.add(path);
      return;
    }
    for (final task in tasksInSource(path, source)) {
      if (_private(task.tags)) {
        tasks
          ..add((path, task.id))
          ..add((path, task.text));
      }
    }
  }

  // One after another they take minutes on a phone's folder access.
  const together = 16;
  for (var start = 0; start < paths.length; start += together) {
    final some = paths.skip(start).take(together).toList();
    final sources = await Future.wait(some.map(read));
    for (final (i, path) in some.indexed) {
      check(path, sources[i]);
    }
  }
  return _calendarText(
    index,
    entries.where(
      (entry) =>
          !pages.contains(entry.path) &&
          !tasks.contains((entry.path, entry.task?.id)) &&
          !tasks.contains((entry.path, entry.task?.text)),
    ),
    'Anthorum',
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
    'BYYEARDAY',
    'BYMONTH',
    'BYSETPOS',
    'WKST',
  };
  const names = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
  Set<int?>? numbers(String part) =>
      parts[part]?.split(',').map(int.tryParse).toSet();
  final frequency = parts['FREQ'];
  final every = int.parse(parts['INTERVAL'] ?? '1');
  final count = int.tryParse(parts['COUNT'] ?? '');
  final until = parts['UNTIL'];
  final months = numbers('BYMONTH');
  final monthDays = numbers('BYMONTHDAY');
  final yearDays = numbers('BYYEARDAY');
  final positions = numbers('BYSETPOS');
  final weekStart = names.indexOf(parts['WKST'] ?? 'MO') + 1;
  // Weekday and which one of the month or year, 0 for each: `2MO`, `-1FR`.
  final days = parts['BYDAY']?.split(',').map((day) {
    final match = RegExp(r'^([+-]?\d{1,2})?([A-Z]{2})$').firstMatch(day);
    return (int.parse(match?[1] ?? '0'), names.indexOf(match?[2] ?? '') + 1);
  }).toSet();
  final monthly = frequency == 'MONTHLY';
  final yearly = frequency == 'YEARLY';
  if (!parts.keys.every(known.contains) ||
      weekStart == 0 ||
      (days?.any((day) => day.$2 == 0) ?? false) ||
      (!monthly && !yearly && (days?.any((day) => day.$1 != 0) ?? false)) ||
      (!yearly && yearDays != null)) {
    return first;
  }
  final local = first.toLocal();
  final today = DateTime(now.year, now.month, now.day);
  final start = DateTime.utc(local.year, local.month, local.day);

  /// Whether [day] is number [of] of its kind among [last], from either end.
  bool isNumber(int of, int day, int last) => of == day || of == day - last - 1;

  bool onDay(DateTime day) {
    final last = DateTime.utc(day.year, day.month + 1, 0).day;
    if (months != null && !months.contains(day.month)) return false;
    if (monthDays != null &&
        !monthDays.any((of) => of != null && isNumber(of, day.day, last))) {
      return false;
    }
    final yearDay = day.difference(DateTime.utc(day.year)).inDays + 1;
    final yearLast = DateTime.utc(
      day.year,
      12,
      31,
    ).difference(DateTime.utc(day.year - 1, 12, 31)).inDays;
    if (yearDays != null &&
        !yearDays.any((of) => of != null && isNumber(of, yearDay, yearLast))) {
      return false;
    }
    if (days != null) {
      // The nth weekday counts in the month, or in the year without BYMONTH.
      final (at, size) = monthly || months != null
          ? (day.day, last)
          : (yearDay, yearLast);
      return days.any(
        (of) =>
            of.$2 == day.weekday &&
            (of.$1 == 0 ||
                of.$1 == (at - 1) ~/ 7 + 1 ||
                of.$1 == -((size - at) ~/ 7 + 1)),
      );
    }
    if (monthDays != null || yearDays != null) return true;
    // Nothing says which day: that of the first date. A month without it is
    // skipped, as calendars do.
    return switch (frequency) {
      'DAILY' => true,
      'WEEKLY' => day.weekday == start.weekday,
      'MONTHLY' => day.day == start.day,
      _ => day.day == start.day && (months != null || day.month == start.month),
    };
  }

  /// The first day of day, week, month or year number [n] of the repeat.
  DateTime period(int n) => switch (frequency) {
    'DAILY' => start.add(Duration(days: n)),
    'WEEKLY' => start.add(
      Duration(days: 7 * n - (start.weekday - weekStart) % 7),
    ),
    'MONTHLY' => DateTime.utc(start.year, start.month + n),
    _ => DateTime.utc(start.year + n),
  };

  var result = first;
  var seen = 0;
  // Far enough for a yearly 29 February or a daily task from decades ago.
  final far = start.add(const Duration(days: 40000));
  for (var n = 0; period(n).isBefore(far); n += every) {
    final next = period(n + 1);
    final all = [
      for (
        var day = period(n);
        day.isBefore(next);
        day = day.add(const Duration(days: 1))
      )
        if (onDay(day)) day,
    ];
    for (final (i, day) in all.indexed) {
      if (positions != null &&
          !positions.any(
            (of) => of != null && isNumber(of, i + 1, all.length),
          )) {
        continue;
      }
      if (day.isBefore(start)) continue;
      // The rule's end is a day by now, see [_rule].
      if (until != null && _day(day).compareTo(until) > 0) return result;
      result = DateTime(day.year, day.month, day.day, local.hour, local.minute);
      if (!result.isBefore(today) || ++seen == count) return result;
    }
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
