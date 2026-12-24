import 'package:anthorum_core/anthorum_core.dart';

/// A made-up year up to 24 December 2026: three days of every four, a long run
/// in March, and more words in some months.
({YearRecap recap, UsageCount usage}) demoYear() {
  const perMonth = [310, 420, 980, 760, 540, 300, 180, 220, 610, 700, 520, 450];
  final words = <DateTime, int>{};
  for (
    var day = DateTime.utc(2026, 1, 5);
    !day.isAfter(DateTime.utc(2026, 12, 24));
    day = day.add(const Duration(days: 1))
  ) {
    final march = day.month == 3 && day.day <= 26;
    if (!march && (day.day * 7 + day.month) % 4 == 0) continue;
    words[day] = perMonth[day.month - 1] + day.day * 9 % 70;
  }
  words[DateTime.utc(2026, 3, 14)] = 2140;
  return (
    recap: YearRecap(
      year: 2026,
      wordsByDay: words,
      words: words.values.fold(0, (sum, n) => sum + n),
      notes: 402,
      tasksDone: 318,
      people: 27,
      articles: 64,
      pictures: 210,
      recordings: 12,
    ),
    usage: const UsageCount(letters: 48210, metres: 1188, since: '2026-12-24'),
  );
}
