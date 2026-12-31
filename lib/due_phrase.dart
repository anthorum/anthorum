/// Finds a deadline written in plain words at the end of a line, such as
/// "Essay on Bauhaus due tomorrow", so the app can offer to make it a task
/// (persona night N-003: no syntax needs to be known).
library;

import 'package:anthorum_core/models.dart' show tryParseRealDate;
import 'package:anthorum_core/scanner.dart' show setTaskProperty;

import 'controlled_editor.dart' show taskSnippet;

/// A line that names a deadline: [text] is the task without the deadline
/// words, [due] the ISO day, [phrase] the words as written ("tomorrow").
class DueLine {
  const DueLine({required this.text, required this.due, required this.phrase});

  final String text;
  final String due;
  final String phrase;

  @override
  bool operator ==(Object other) =>
      other is DueLine &&
      other.text == text &&
      other.due == due &&
      other.phrase == phrase;

  @override
  int get hashCode => Object.hash(text, due, phrase);

  @override
  String toString() => 'DueLine($text, $due, $phrase)';
}

const _weekdays = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];
const _months = [
  'jan',
  'feb',
  'mar',
  'apr',
  'may',
  'jun',
  'jul',
  'aug',
  'sep',
  'oct',
  'nov',
  'dec',
];

final _weekday =
    r'(?:mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun)(?:day|nesday|sday|rsday|urday)?';
final _month =
    r'(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?';
final _when =
    '(today|tonight|tomorrow|next week|(?:next )?$_weekday'
    r'|\d{4}-\d{2}-\d{2}'
    '|\\d{1,2}(?:st|nd|rd|th)? $_month'
    '|$_month \\d{1,2}(?:st|nd|rd|th)?)';
final _pattern = RegExp(
  '^(.*?\\S)[ \\t,;:-]+(?:is )?(?:due|by|until|deadline)[ \\t:]+(?:on )?$_when[ \\t.!]*\$',
  caseSensitive: false,
);

/// Line prefixes the editor shows before the words: a bullet or number and
/// a capture time ("• 10:42 ").
final linePrefix = RegExp(r'^\s*(?:[-•*]\s+|\d+\.\s+)?(?:\d{1,2}:\d{2}\s+)?');

String _day(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// The line of [text] around [caret] and the line before it (the one just
/// finished with Enter); the last lines when the caret is not placed.
List<String> caretLines(String text, int? caret) {
  final at = (caret ?? text.length).clamp(0, text.length);
  final start = at == 0 ? 0 : text.lastIndexOf('\n', at - 1) + 1;
  final end = text.indexOf('\n', at);
  final current = text.substring(start, end < 0 ? text.length : end);
  if (start == 0) return [current];
  final before = start == 1 ? 0 : text.lastIndexOf('\n', start - 2) + 1;
  return [current, text.substring(before, start - 1)];
}

/// The deadline in [line] relative to [today], or null.
DueLine? findDueLine(String line, DateTime today) {
  final body = line.substring(linePrefix.matchAsPrefix(line)?.end ?? 0);
  final match = _pattern.firstMatch(body.trim());
  if (match == null) return null;
  final text = match.group(1)!.trim();
  final phrase = match.group(2)!.toLowerCase();
  final day = DateTime(today.year, today.month, today.day);
  final due = _resolve(phrase, day);
  if (due == null || text.isEmpty) return null;
  return DueLine(text: text, due: _day(due), phrase: match.group(2)!);
}

DateTime? _resolve(String phrase, DateTime today) {
  DateTime plus(int days) =>
      DateTime(today.year, today.month, today.day + days);
  switch (phrase) {
    case 'today' || 'tonight':
      return today;
    case 'tomorrow':
      return plus(1);
    case 'next week':
      return plus(7);
  }
  if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(phrase)) {
    return tryParseRealDate(phrase);
  }
  final next = phrase.startsWith('next ');
  final word = next ? phrase.substring(5) : phrase;
  final weekday = _weekdays.indexWhere(
    (d) => d.startsWith(word.substring(0, 3)),
  );
  if (weekday >= 0 && RegExp('^$_weekday\$').hasMatch(word)) {
    var ahead = (weekday + 1 - today.weekday) % 7;
    if (next && ahead == 0) ahead = 7;
    return plus(ahead);
  }
  final parts = RegExp(r'(\d{1,2})|([a-z]+)').allMatches(phrase).toList();
  final dayPart = parts.where((m) => m.group(1) != null).firstOrNull;
  final monthPart = parts
      .where(
        (m) =>
            m.group(2) != null && _months.contains(m.group(2)!.substring(0, 3)),
      )
      .firstOrNull;
  if (dayPart == null || monthPart == null) return null;
  final month = _months.indexOf(monthPart.group(2)!.substring(0, 3)) + 1;
  final dayOfMonth = int.parse(dayPart.group(1)!);
  if (dayOfMonth < 1 || dayOfMonth > 31) return null;
  var date = DateTime(today.year, month, dayOfMonth);
  if (date.month != month) return null;
  if (date.isBefore(today)) date = DateTime(today.year + 1, month, dayOfMonth);
  return date;
}

/// [source] with the source line whose words read [line] turned into a task
/// due [due.due], or null when no such line is found. Only a plain line or a
/// list item is changed, and the time it was written at stays as the task's
/// `captured` property; the task gets blank lines around it, as a block.
String? replaceLineWithTask(
  String source,
  String line,
  DueLine due,
  String id,
) {
  final want = line.substring(linePrefix.matchAsPrefix(line)?.end ?? 0).trim();
  final lines = source.split('\n');
  for (var i = lines.length - 1; i >= 0; i--) {
    final raw = lines[i];
    if (raw.trimLeft().startsWith('#') || raw.trimLeft().startsWith('=')) {
      continue;
    }
    final words = raw.substring(linePrefix.matchAsPrefix(raw)?.end ?? 0).trim();
    if (words != want) continue;
    var snippet = taskSnippet(id: id, text: due.text, due: due.due);
    final time = RegExp(
      r'(\d{1,2}:\d{2})\s+$',
    ).firstMatch(linePrefix.stringMatch(raw) ?? '')?[1];
    if (time != null) {
      snippet = setTaskProperty(snippet, id, 'captured', time);
    }
    final before = lines.sublist(0, i);
    final after = lines.sublist(i + 1);
    while (before.isNotEmpty && before.last.trim().isEmpty) {
      before.removeLast();
    }
    while (after.isNotEmpty && after.first.trim().isEmpty) {
      after.removeAt(0);
    }
    final result = [
      ...before,
      if (before.isNotEmpty) '',
      snippet,
      if (after.isNotEmpty) '',
      ...after,
    ].join('\n');
    return source.endsWith('\n') && !result.endsWith('\n')
        ? '$result\n'
        : result;
  }
  return null;
}
