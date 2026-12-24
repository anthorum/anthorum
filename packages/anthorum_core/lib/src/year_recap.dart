import 'dart:convert';

import 'document_status.dart' show typstWordCount;
import 'habits.dart' show completedDay, habitDay;
import 'models.dart';
import 'origin.dart';
import 'scanner.dart';

/// A person's year in numbers, counted from their own notes. Nothing in it
/// names a page or a person, so it can be shown to others.
class YearRecap {
  YearRecap({
    required this.year,
    required this.wordsByDay,
    required this.words,
    required this.notes,
    required this.tasksDone,
    required this.people,
    required this.articles,
    required this.pictures,
    required this.recordings,
    this.longPages = 0,
  });

  final int year;

  /// Words per day somebody wrote on, as UTC midnights. A day is the date a
  /// page carries, not the day its file changed: a sync touches files too.
  final Map<DateTime, int> wordsByDay;

  final int words, notes, tasksDone;

  /// People whose page a note of the year links to.
  final int people;
  final int articles, pictures, recordings;

  /// Pages left out of the words for having more than [longPageWords].
  final int longPages;

  Set<DateTime> get days => wordsByDay.keys.toSet();

  /// The most days in a row with something written.
  int get longestStreak {
    var best = 0;
    for (final day in wordsByDay.keys) {
      if (wordsByDay.containsKey(day.subtract(const Duration(days: 1)))) {
        continue;
      }
      var length = 1;
      while (wordsByDay.containsKey(day.add(Duration(days: length)))) {
        length++;
      }
      if (length > best) best = length;
    }
    return best;
  }

  /// The day with the most words, the first of equals.
  ({DateTime day, int words})? get busiestDay {
    ({DateTime day, int words})? best;
    for (final MapEntry(key: day, value: words) in wordsByDay.entries) {
      if (best == null ||
          words > best.words ||
          (words == best.words && day.isBefore(best.day))) {
        best = (day: day, words: words);
      }
    }
    return best;
  }

  /// Words per month, January first.
  List<int> get wordsByMonth {
    final months = List.filled(12, 0);
    wordsByDay.forEach((day, words) => months[day.month - 1] += words);
    return months;
  }

  bool get isEmpty =>
      wordsByDay.isEmpty && tasksDone + articles + pictures + recordings == 0;

  Map<String, Object?> toJson() => {
    'year': year,
    'words': words,
    'notes': notes,
    'days': wordsByDay.length,
    'longestStreak': longestStreak,
    'busiestDay': busiestDay?.day.toIso8601String().substring(0, 10),
    'busiestDayWords': busiestDay?.words ?? 0,
    'wordsByMonth': wordsByMonth,
    'tasksDone': tasksDone,
    'people': people,
    'articles': articles,
    'pictures': pictures,
    'recordings': recordings,
    'longPages': longPages,
  };
}

/// The year a recap is about on [today]: in January the one that just ended.
int recapYear(DateTime today) => today.month == 1 ? today.year - 1 : today.year;

final _pathDay = RegExp(r'(?:^|/)(\d{4})-?(\d{2})-?(\d{2})(?!\d)[^/]*\.typ$');

/// The day a page is from: the date it carries, else the one its file name
/// starts with. Null when neither says.
DateTime? noteDay(NoteRef note) {
  final date = DateTime.tryParse(note.date ?? '');
  if (date != null) {
    return note.date!.trim().length == 10
        ? DateTime.utc(date.year, date.month, date.day)
        : habitDay(date);
  }
  final match = _pathDay.firstMatch(note.path);
  if (match == null) return null;
  final [year, month, day] = [
    for (var i = 1; i < 4; i++) int.parse(match.group(i)!),
  ];
  final parsed = DateTime.utc(year, month, day);
  return parsed.month == month && parsed.day == day ? parsed : null;
}

/// Whether the person wrote the page: not clipped, read from a picture or a
/// recording, or saved by an agent.
bool isOwnWriting(NoteRef note) =>
    originOf(note) == NoteOrigin.typed &&
    note.kind != 'paper' &&
    !note.isProjectFile &&
    !note.properties.containsKey('agent') &&
    !note.properties.containsKey('owner') &&
    !note.path.startsWith('notes/records/');

/// Nobody types this much on one page in a day: it was pasted or made by a
/// program, and one such page can outweigh a month of writing.
const longPageWords = 10000;

const _spoken = {
  'tylog.ref-note',
  'tylog.tag',
  'tylog.task',
  'tylog.date-ref',
  'tylog.attachment',
  'link',
  'image',
};
final _url = RegExp(r'\bhttps?://\S+');
final _titleLine = RegExp(r'^\s*=[ \t].*$', multiLine: true);

/// Words a person wrote on a page: the text of tasks and links counts, the
/// header, addresses, ids and dates of calls do not. A daily page's title is
/// its date, so [skipTitle] leaves the first heading out.
int writtenWords(String source, {bool skipTitle = false}) {
  var text = source.substring(noteHeaderEnd(source) ?? 0);
  if (skipTitle) text = text.replaceFirst(_titleLine, '');
  final out = StringBuffer();
  var at = 0;
  for (final call in locateTypstCalls(text, names: _spoken)) {
    final body = call.name == 'tylog.task'
        ? taskField(call.source, 'text')
        : _body(call.source);
    out
      ..write(text.substring(at, call.start))
      ..write(' ${body ?? ''} ');
    at = call.end;
  }
  out.write(text.substring(at));
  return typstWordCount(out.toString().replaceAll(_url, ' '));
}

/// The `[text]` after a call's arguments.
String? _body(String call) {
  if (!call.endsWith(']')) return null;
  final open = RegExp(r'\)\s*\[').firstMatch(call);
  return open == null ? null : call.substring(open.end, call.length - 1);
}

/// Counts [year] up to [today] from the notes of [index]. It only reads:
/// [read] gives a page's text, or null when it cannot be read. It uses no
/// network and no model.
Future<YearRecap> countYear(
  VaultIndex index,
  int year, {
  required DateTime today,
  required Future<String?> Function(String path) read,
  void Function(int done, int total)? onProgress,
}) async {
  final last = habitDay(today);
  bool inYear(DateTime? day) =>
      day != null && day.year == year && !day.isAfter(last);

  final dayOf = {
    for (final note in index.notesByPath.values)
      if (noteDay(note) case final day? when inYear(day)) note: day,
  };
  final own = [
    for (final note in dayOf.keys)
      if (isOwnWriting(note)) note,
  ];

  final wordsByDay = <DateTime, int>{};
  var words = 0, notes = 0, done = 0, longPages = 0;
  const together = 16;
  for (var i = 0; i < own.length; i += together) {
    final batch = own.skip(i).take(together).toList();
    final texts = await Future.wait([
      for (final note in batch) read(note.path),
    ]);
    for (final (n, note) in batch.indexed) {
      final count = switch (texts[n]) {
        final text? => writtenWords(text, skipTitle: note.kind == 'daily'),
        null => 0,
      };
      done++;
      // An opened but empty daily page is not a day of writing.
      if (count == 0) continue;
      if (count > longPageWords) {
        longPages++;
        continue;
      }
      notes++;
      words += count;
      wordsByDay.update(
        dayOf[note]!,
        (sum) => sum + count,
        ifAbsent: () => count,
      );
    }
    onProgress?.call(done, own.length);
  }

  final links = LinkResolver(index.notesByPath.values);
  final people = {
    for (final note in own)
      for (final target in note.outgoingLinks)
        if (links.resolve(target).path case final path?
            when index.notesByPath[path]?.kind == 'person')
          path,
  };

  var tasksDone = 0;
  for (final task in index.tasks) {
    if (task.completed.isNotEmpty) {
      tasksDone += task.completed
          .where((entry) => inYear(completedDay(entry)))
          .length;
    } else if (task.status == 'done' &&
        dayOf.containsKey(index.notesByPath[task.notePath])) {
      // Ticked before the app kept the time: the day of its page.
      tasksDone++;
    }
  }

  int ofKind(String kind) =>
      dayOf.keys.where((note) => note.kind == kind).length;
  return YearRecap(
    year: year,
    wordsByDay: wordsByDay,
    words: words,
    notes: notes,
    tasksDone: tasksDone,
    people: people.length,
    articles: ofKind('article'),
    pictures: {
      for (final note in own)
        for (final file in note.attachments)
          if (file.kind == 'image') file.path,
    }.length,
    recordings: ofKind('audio'),
    longPages: longPages,
  );
}

/// What this device counted while the app was used: letters typed and the way
/// scrolled, per year. It stays on the device and holds no text.
class UsageCount {
  const UsageCount({this.letters = 0, this.metres = 0, this.since});

  final int letters;
  final double metres;

  /// The day counting started that year, `YYYY-MM-DD`.
  final String? since;

  UsageCount plus(int letters, double metres, DateTime now) => UsageCount(
    letters: this.letters + letters,
    metres: this.metres + metres,
    since: since ?? habitDay(now).toIso8601String().substring(0, 10),
  );
}

/// The counts per year from their file; a damaged file starts again.
Map<int, UsageCount> decodeUsage(String text) {
  try {
    return {
      for (final MapEntry(:key, :value) in (jsonDecode(text) as Map).entries)
        int.parse(key as String): UsageCount(
          letters: (value as Map)['letters'] as int,
          metres: (value['metres'] as num).toDouble(),
          since: value['since'] as String?,
        ),
    };
  } catch (_) {
    return {};
  }
}

String encodeUsage(Map<int, UsageCount> years) => jsonEncode({
  for (final MapEntry(key: year, value: count) in years.entries)
    '$year': {
      'letters': count.letters,
      'metres': double.parse(count.metres.toStringAsFixed(2)),
      'since': count.since,
    },
});

/// Lengths people know, in metres, shortest first.
const _lengths = [
  (8.8, 'city bus', 'city buses in a row'),
  (330.0, 'Eiffel Tower', 'Eiffel Towers'),
  (8849.0, 'Mount Everest', 'Mount Everests'),
  (42195.0, 'marathon', 'marathons'),
  (384400000.0, 'trip to the Moon', 'trips to the Moon'),
];

/// [metres] in something people know: "3.6 Eiffel Towers". Empty while it is
/// shorter than all of them.
String scrolledAs(double metres) {
  final known = _lengths.where((length) => metres >= length.$1).lastOrNull;
  if (known == null) return '';
  final (size, one, many) = known;
  final shown = _short(metres / size);
  return '$shown ${shown == '1' ? one : many}';
}

/// [words] as a printed book: "24 book pages", "2.3 novels". Empty below a
/// page of 300 words; a novel here has 80,000.
String wordsAsBook(int words) {
  if (words >= 80000) {
    final shown = _short(words / 80000);
    return '$shown ${shown == '1' ? 'novel' : 'novels'}';
  }
  final pages = words ~/ 300;
  return pages == 0 ? '' : '$pages ${pages == 1 ? 'book page' : 'book pages'}';
}

String _short(double value) => value < 9.95
    ? value.toStringAsFixed(1).replaceFirst('.0', '')
    : '${value.round()}';

/// How far of the way to the Moon [metres] is, as "0.0003%".
String wayToMoon(double metres) {
  final percent = metres / 384400000 * 100;
  if (percent >= 1) return '${percent.toStringAsFixed(1)}%';
  if (percent <= 0) return '0%';
  var digits = 1;
  while (digits < 9 && double.parse(percent.toStringAsFixed(digits)) == 0) {
    digits++;
  }
  return '${percent.toStringAsFixed(digits)}%';
}
