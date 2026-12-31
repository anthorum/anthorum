import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';

import 'package:anthorum_ui/date_format.dart';

/// Logseq-style month grid: days carrying journal entries or references are
/// marked, tapping any day opens (or creates) that day's journal file.
class MonthCalendar extends StatefulWidget {
  const MonthCalendar({
    super.key,
    required this.dayMarks,
    required this.onOpenDay,
    this.screenshotDays = const {},
    this.initialMonth,
    this.currentDay,
    this.onDaySelected,
  });

  /// Which days have a journal file and which are only referenced, derived
  /// once per index by the controller. Deriving it here re-walked the whole
  /// vault on every month page and every rebuild.
  final ({Set<String> daily, Set<String> refs}) dayMarks;
  final ValueChanged<DateTime> onOpenDay;
  final Set<String> screenshotDays;
  final DateTime? initialMonth;

  /// The day that is open now: outlined, so it reads differently from today.
  final DateTime? currentDay;

  /// When set, tapping a day selects it (calls this) instead of opening it;
  /// the header keeps a direct "open" affordance per day via double tap.
  final ValueChanged<DateTime>? onDaySelected;

  @override
  State<MonthCalendar> createState() => _MonthCalendarState();
}

class _MonthCalendarState extends State<MonthCalendar> {
  late DateTime month;
  DateTime? selected;
  DateTime? _tapped;

  static const _weekdays = ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];
  @override
  void initState() {
    super.initState();
    final base = widget.initialMonth ?? DateTime.now();
    month = DateTime(base.year, base.month);
  }

  void _page(int delta) =>
      setState(() => month = DateTime(month.year, month.month + delta));

  @override
  Widget build(BuildContext context) {
    final marks = widget.dayMarks;
    final scheme = Theme.of(context).colorScheme;
    final today = DateTime.now();
    final leading = DateTime(month.year, month.month, 1).weekday - 1;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final cells = <Widget>[
      for (var i = 0; i < leading; i++) const SizedBox.shrink(),
      for (var day = 1; day <= daysInMonth; day++)
        _dayCell(DateTime(month.year, month.month, day), marks, scheme, today),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Previous month',
              icon: const Icon(Icons.chevron_left),
              onPressed: () => _page(-1),
            ),
            Expanded(
              child: Text(
                monthYear(month),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            IconButton(
              tooltip: 'Next month',
              icon: const Icon(Icons.chevron_right),
              onPressed: () => _page(1),
            ),
          ],
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = math.max(constraints.maxWidth, 7 * kMinTapTarget);
            // One scaled line of the day number (about 20 dp at 1x) plus the 6 dp dot row and room.
            final textHeight = MediaQuery.textScalerOf(context).scale(20) + 14;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: width,
                child: Column(
                  children: [
                    Row(
                      children: [
                        for (final label in _weekdays)
                          Expanded(
                            child: Text(
                              label,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: kSpace4),
                    GridView.count(
                      crossAxisCount: 7,
                      mainAxisExtent: math.max(kMinTapTarget, textHeight),
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      children: cells,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _dayCell(
    DateTime day,
    ({Set<String> daily, Set<String> refs}) marks,
    ColorScheme scheme,
    DateTime today,
  ) {
    final iso = isoDay(day);
    final isToday =
        day.year == today.year &&
        day.month == today.month &&
        day.day == today.day;
    final isSelected =
        selected != null &&
        day.year == selected!.year &&
        day.month == selected!.month &&
        day.day == selected!.day;
    final isCurrent =
        widget.currentDay != null && isoDay(widget.currentDay!) == iso;
    final hasDaily = marks.daily.contains(iso);
    final hasRefs = marks.refs.contains(iso);
    return InkWell(
      key: Key('calendar-day-$iso'),
      borderRadius: BorderRadius.circular(kRadiusSmall),
      onTap: () {
        if (widget.onDaySelected == null) {
          widget.onOpenDay(day);
        } else {
          // Two taps open the day. A double-tap detector would hold back every
          // single tap to wait for the second.
          final now = DateTime.now();
          final again =
              isSelected &&
              _tapped != null &&
              now.difference(_tapped!) < kDoubleTapTimeout;
          _tapped = again ? null : now;
          if (again) {
            widget.onOpenDay(day);
            return;
          }
          setState(() => selected = day);
          widget.onDaySelected!(day);
        }
      },
      child: Container(
        alignment: Alignment.center,
        decoration: isSelected || isCurrent
            ? BoxDecoration(
                color: isSelected ? scheme.secondaryContainer : null,
                border: isCurrent
                    ? Border.all(color: scheme.primary, width: 2)
                    : null,
                borderRadius: BorderRadius.circular(kRadiusSmall),
              )
            : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              alignment: Alignment.center,
              decoration: isToday
                  ? BoxDecoration(
                      color: scheme.primaryContainer,
                      shape: BoxShape.circle,
                    )
                  : null,
              child: Text(
                '${day.day}',
                semanticsLabel: [
                  '${day.day} ${monthName(day.month)}',
                  if (isToday) 'today',
                  if (hasDaily) 'journal',
                  if (hasRefs) 'mentioned',
                  if (widget.screenshotDays.contains(iso)) 'screenshots',
                ].join(', '),
              ),
            ),
            SizedBox(
              height: 6,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasDaily) _dot(scheme.primary),
                  if (hasDaily && hasRefs) const SizedBox(width: 2),
                  if (hasRefs) _dot(scheme.tertiary, ring: true),
                  if (widget.screenshotDays.contains(iso))
                    Icon(
                      AppIcons.screenshot,
                      key: Key('screenshot-marker-$iso'),
                      size: 6,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// A day's journal is a full dot, a mention a [ring]: not told apart by
  /// colour alone.
  Widget _dot(Color color, {bool ring = false}) => Container(
    width: 5,
    height: 5,
    decoration: BoxDecoration(
      color: ring ? null : color,
      border: ring ? Border.all(color: color) : null,
      shape: BoxShape.circle,
    ),
  );
}
