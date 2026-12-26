import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime(2026, 12, 24, 9, 30); // a Thursday
  final today = habitDay(now);
  DateTime ago(int days) => today.subtract(Duration(days: days));

  String task({
    String id = 'read',
    String rule = 'RRULE:FREQ=DAILY',
    String rest = '',
  }) => '#anthorum.task(id: "$id", text: "Read", recurrence: "$rule",$rest)\n';

  Habit habit(Iterable<int> daysAgo, {String rule = 'RRULE:FREQ=DAILY'}) =>
      Habit(
        id: 'read',
        text: 'Read',
        recurrence: rule,
        days: {for (final d in daysAgo) ago(d)},
      );

  test('only repeating tasks that are not cancelled are habits', () {
    final habits = habitsIn(
      '${task()}#anthorum.task(id: "once", text: "Once")\n'
      '${task(id: "gone", rest: ' status: "cancelled",')}'
      '#tylog.task(id: "old", text: "Old name", recurrence: "RRULE:FREQ=WEEKLY")\n',
    );
    expect(habits.map((h) => h.id), ['read', 'old']);
  });

  test('today: tick uses the task\'s own completion, untick takes it out', () {
    final ticked = toggleHabitDay(task(), 'read', today, now);
    expect(habitsIn(ticked).single.days, {today});
    expect(ticked, contains(now.toUtc().toIso8601String()));
    final off = toggleHabitDay(ticked, 'read', today, now);
    expect(habitsIn(off).single.days, isEmpty);
  });

  test('a day ticked twice goes with one untick, other days stay', () {
    final source = task(
      rest: ' completed: ("2026-12-20", "2026-12-20", "2026-12-19",),',
    );
    final off = toggleHabitDay(source, 'read', ago(4), now);
    expect(habitsIn(off).single.days, {ago(5)});
  });

  test('a missed day can be ticked, a coming day cannot', () {
    final source = toggleHabitDay(task(), 'read', ago(3), now);
    expect(habitsIn(source).single.days, {ago(3)});
    expect(toggleHabitDay(source, 'read', ago(-1), now), source);
  });

  test('a streak survives an open today and ends at a missed day', () {
    expect(habitStreak(habit([1, 2, 3, 5]), today), 3);
    expect(habitStreak(habit([0, 1, 2, 3, 5]), today), 4);
    expect(habitStreak(habit([2, 3]), today), 0);
  });

  test('a weekday habit is not broken by the weekend', () {
    const rule = 'RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR';
    // Thu 24, Wed 23, Tue 22, Mon 21, Fri 18.
    expect(habitStreak(habit([0, 1, 2, 3, 6], rule: rule), today), 5);
    expect(habitStreak(habit([0], rule: 'RRULE:FREQ=WEEKLY'), today), isNull);
  });

  test('the summary counts the shown year only', () {
    expect(habitSummary(habit([0]), today), '1 day in the last year');
    expect(
      habitSummary(habit([0, 1, 400]), today),
      '2 days in a row · 2 in the last year',
    );
  });

  test('the year starts on a Monday and holds 53 weeks', () {
    final start = habitYearStart(today);
    expect(start.weekday, DateTime.monday);
    expect(today.difference(start).inDays ~/ 7, habitWeeks - 1);
  });

  test('Preview and PDF draw the fence, a note without habits keeps it', () {
    const fence = '```habits\n```\n';
    final drawn = withMermaidDrawings('${task()}\n$fence');
    expect(drawn, isNot(contains('```habits')));
    expect(drawn, contains('0 days in the last year'));
    expect(withMermaidDrawings('Text\n\n$fence'), 'Text\n\n$fence');
  });
}
