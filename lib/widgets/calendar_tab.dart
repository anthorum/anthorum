// Surface: libraryCalendar
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'screenshot_strip.dart';

import '../index_views.dart';
import 'package:anthorum_core/models.dart';
import '../month_calendar.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'task_row.dart';
import 'package:anthorum_ui/ds/constants.dart';

class CalendarTab extends StatefulWidget {
  const CalendarTab({
    super.key,
    this.imageResolver,
    required this.index,
    required this.calendar,
    required this.dayMarks,
    this.indexing = false,
    this.onSetStatus,
    this.onSetField,
    required this.onOpenPath,
    required this.onOpenDay,
    this.onDaySelected,
  });

  /// Told the chosen day, today at first, so a new event starts on it.
  final ValueChanged<DateTime>? onDaySelected;

  final Future<Uint8List?> Function(String)? imageResolver;
  final VaultIndex? index;

  /// Derived once per index by the controller — walking `index.calendar` here
  /// meant two full passes over the vault plus a sort on every frame.
  final List<CalendarItem> calendar;
  final ({Set<String> daily, Set<String> refs}) dayMarks;
  final bool indexing;
  final Future<void> Function(TaskRef, String)? onSetStatus;
  final Future<void> Function(TaskRef, String, String)? onSetField;
  final ValueChanged<String> onOpenPath;
  final ValueChanged<DateTime> onOpenDay;

  @override
  State<CalendarTab> createState() => _CalendarTabState();
}

class _CalendarTabState extends State<CalendarTab> {
  DateTime selected = DateTime.now();

  Set<String> get _shotDays =>
      widget.index?.view(
        'screenshot days',
        () => {
          for (final n in widget.index!.notesOfKindView('screenshot')) ?n.date,
        },
      ) ??
      const {};

  List<CalendarItem>? _itemsFor;
  Map<String, List<CalendarItem>> _itemsByDay = const {};
  final _journalDays = <String>{};

  /// The calendar is a new list whenever the index changes.
  List<CalendarItem> _itemsOn(String day) {
    if (!identical(_itemsFor, widget.calendar)) {
      _itemsFor = widget.calendar;
      _itemsByDay = {};
      _journalDays.clear();
      for (final item in widget.calendar) {
        if (item.kind == CalendarItemKind.task) continue;
        // "Open journal" above the list opens it.
        if (item.kind == CalendarItemKind.daily) {
          _journalDays.add(item.date);
          continue;
        }
        (_itemsByDay[item.date] ??= []).add(item);
      }
    }
    return _itemsByDay[day] ?? const [];
  }

  List<TaskRef> _tasksOn(String day) {
    final byDay = widget.index?.view('tasks by day', () {
      final days = <String, List<TaskRef>>{};
      for (final task in widget.index!.tasks) {
        for (final day in {
          for (final date in [task.due, task.scheduled])
            if (date != null && date.length >= 10) date.substring(0, 10),
        }) {
          (days[day] ??= []).add(task);
        }
      }
      return days;
    });
    return byDay?[day] ?? const [];
  }

  @override
  void initState() {
    super.initState();
    widget.onDaySelected?.call(selected);
  }

  void _select(DateTime day) {
    setState(() => selected = day);
    widget.onDaySelected?.call(day);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => _list(context, listEndInset(box.maxWidth)),
  );

  Widget _list(BuildContext context, double endInset) {
    final iso = isoDay(selected);
    final items = _itemsOn(iso);
    final tasks = _tasksOn(iso);
    const headerCount = 4;
    final nothing =
        items.isEmpty && tasks.isEmpty && !_journalDays.contains(iso);
    final itemCount = headerCount + (nothing ? 1 : items.length + tasks.length);
    return ListView.builder(
      // Clear of Library's New at the end (persona roles 2026-12-16).
      padding: EdgeInsets.fromLTRB(
        kSpace8,
        0,
        kSpace8 + endInset,
        kFabClearance,
      ),
      itemCount: itemCount,
      itemBuilder: (context, i) {
        switch (i) {
          case 0:
            return MonthCalendar(
              dayMarks: widget.dayMarks,
              screenshotDays: _shotDays,
              initialMonth: selected,
              onDaySelected: _select,
              onOpenDay: widget.onOpenDay,
            );
          case 1:
            return const Divider();
          case 2:
            return ListTile(
              leading: const Icon(AppIcons.daily),
              title: Text('Open journal $iso'),
              onTap: () => widget.onOpenDay(selected),
            );
          case 3:
            return ScreenshotStrip(
              index: widget.index,
              day: iso,
              onOpenPath: widget.onOpenPath,
              imageResolver: widget.imageResolver,
            );
          default:
            if (nothing) {
              return ListTile(
                leading: widget.indexing
                    ? const LoadingIndicator(size: kIconSmall, strokeWidth: 2)
                    : const Icon(AppIcons.calendarEvent),
                title: Text(
                  widget.indexing ? 'Indexing…' : 'Nothing on this day yet',
                ),
                subtitle: widget.indexing
                    ? null
                    : const Text('Events and tasks for this day appear here.'),
              );
            }
            if (i - headerCount >= items.length) {
              return TaskRow(
                task: tasks[i - headerCount - items.length],
                onOpenPath: widget.onOpenPath,
                onSetStatus: widget.onSetStatus,
                onSetField: widget.onSetField,
              );
            }
            final item = items[i - headerCount];
            return ListTile(
              leading: Icon(switch (item.kind) {
                CalendarItemKind.task => Icons.task_alt,
                _ => AppIcons.calendarEvent,
              }),
              title: Text(item.title),
              onTap: () => widget.onOpenPath(item.notePath),
            );
        }
      },
    );
  }
}
