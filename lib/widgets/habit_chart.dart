import 'dart:math' as math;

import 'package:anthorum_core/anthorum_core.dart'
    show Habit, habitDay, habitSummary, habitWeeks, habitYearStart;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/day_picker.dart';

/// The habits of a note (a ```habits block): per habit a tick for today and
/// the last year as a heatmap, one square a day, one column a week.
class HabitChart extends StatelessWidget {
  const HabitChart({
    super.key,
    required this.habits,
    this.onToggle,
    this.today,
  });

  final List<Habit> habits;

  /// Ticks or unticks a habit on a day (a UTC midnight). Null: read only.
  final void Function(Habit habit, DateTime day)? onToggle;

  /// Fixes "today" in tests.
  final DateTime? today;

  Future<void> _pickDay(BuildContext context, Habit habit, DateTime day) async {
    DateTime local(DateTime d) => DateTime(d.year, d.month, d.day);
    final picked = await pickDay(
      context,
      title: 'Tick or untick a day',
      initialDate: local(day),
      firstDate: local(habitYearStart(day)),
      lastDate: local(day),
    );
    if (picked != null) onToggle!(habit, habitDay(picked));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final day = habitDay(today ?? DateTime.now());
    if (habits.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: kSpace8),
        child: Text(
          'No habits yet. Add a task to this page and set it to repeat.',
          style: muted,
        ),
      );
    }
    final months = [
      for (var m = 0; m < 12; m++)
        monthDay(DateTime(2000, m + 1)).split(' ')[0],
    ];
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final habit in habits)
            Padding(
              key: ValueKey('habit-${habit.id}'),
              padding: const EdgeInsets.only(bottom: kSpace16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(habit.text, style: theme.textTheme.bodyLarge),
                            Text(habitSummary(habit, day), style: muted),
                          ],
                        ),
                      ),
                      Semantics(
                        label: '${habit.text}, today',
                        child: Checkbox(
                          key: ValueKey('habit-today-${habit.id}'),
                          value: habit.days.contains(day),
                          onChanged: onToggle == null
                              ? null
                              : (_) => onToggle!(habit, day),
                        ),
                      ),
                    ],
                  ),
                  Semantics(
                    button: onToggle != null,
                    label: 'Year of ${habit.text}: ${habitSummary(habit, day)}',
                    child: InkWell(
                      key: ValueKey('habit-year-${habit.id}'),
                      borderRadius: BorderRadius.circular(kRadiusSmall),
                      onTap: onToggle == null
                          ? null
                          : () => _pickDay(context, habit, day),
                      child: CustomPaint(
                        painter: HabitYearPainter(
                          days: habit.days,
                          today: day,
                          done: scheme.primary,
                          open: scheme.surfaceContainerHighest,
                          months: months,
                          label: theme.textTheme.labelSmall!.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        child: LayoutBuilder(
                          builder: (context, constraints) => SizedBox(
                            height:
                                HabitYearPainter.labelHeight +
                                7 * HabitYearPainter.step(constraints.maxWidth),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// One square a day, Monday on top, the current week last, with the months
/// above the weeks they start in.
class HabitYearPainter extends CustomPainter {
  const HabitYearPainter({
    required this.days,
    required this.today,
    required this.done,
    required this.open,
    required this.months,
    required this.label,
  });

  final Set<DateTime> days;
  final DateTime today;
  final Color done, open;
  final List<String> months;
  final TextStyle label;

  static const labelHeight = kSpace16;

  /// Width of a week: the whole year fits, also on a phone.
  static double step(double width) => math.min(kSpace16, width / habitWeeks);

  Color colorOf(DateTime day) => days.contains(day) ? done : open;

  @override
  void paint(Canvas canvas, Size size) {
    final step = HabitYearPainter.step(size.width);
    final side = step * 0.82;
    final start = habitYearStart(today);
    final paint = Paint();
    var labelsEnd = 0.0;
    for (
      var i = 0, day = start;
      !day.isAfter(today);
      i++, day = day.add(const Duration(days: 1))
    ) {
      final x = i ~/ 7 * step;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, labelHeight + i % 7 * step, side, side),
          Radius.circular(step * 0.15),
        ),
        paint..color = colorOf(day),
      );
      if (day.day != 1 || x < labelsEnd) continue;
      final text = TextPainter(
        text: TextSpan(text: months[day.month - 1], style: label),
        textDirection: TextDirection.ltr,
      )..layout();
      if (x + text.width <= size.width) {
        text.paint(canvas, Offset(x, 0));
        labelsEnd = x + text.width + kSpace4;
      }
      text.dispose();
    }
  }

  @override
  bool shouldRepaint(HabitYearPainter old) =>
      today != old.today ||
      done != old.done ||
      open != old.open ||
      label != old.label ||
      days.length != old.days.length ||
      !days.containsAll(old.days);
}
