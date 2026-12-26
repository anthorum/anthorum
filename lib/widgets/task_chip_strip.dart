import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show isOpenLoan, loanOutFor, loanEquipmentIds;
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import '../models.dart';
import '../lab_results.dart';
import 'package:anthorum_ui/date_format.dart';
import '../task_agenda.dart';
import 'task_clock.dart';

class TaskChipStrip extends StatefulWidget {
  const TaskChipStrip({
    super.key,
    required this.task,
    required this.onCommand,
    this.showEmpty = false,
    this.showFieldsMenu = false,
  });
  final TaskRef task;
  final bool showEmpty;

  /// Ends the strip with one "more" chip (command `fields`) while a field is
  /// unset, in place of an empty icon per field (persona night N-012).
  final bool showFieldsMenu;
  final ValueChanged<String> onCommand;
  @override
  State<TaskChipStrip> createState() => _TaskChipStripState();
}

class _TaskChipStripState extends State<TaskChipStrip> {
  Timer? _ticker;
  late TaskRef _task;

  void _updateTask() {
    _task = widget.task;
    _ticker?.cancel();
    if (_task.status == 'doing' && _task.runningClock != null) {
      _ticker = Timer.periodic(
        Duration(seconds: isOpenLoan(_task) ? 60 : 1),
        (_) => setState(() {}),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _updateTask();
  }

  @override
  void didUpdateWidget(TaskChipStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.task != widget.task) _updateTask();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  String _date(String value, DateTime now, {bool absolute = false}) {
    final date = DateTime.tryParse(value);
    if (date == null) return value;
    final day = DateTime(date.year, date.month, date.day);
    final today = DateTime(now.year, now.month, now.day);
    if (!absolute && day == today) return 'Today';
    if (!absolute && day == DateTime(now.year, now.month, now.day + 1)) {
      return 'Tomorrow';
    }
    if (!absolute &&
        day.isAfter(today) &&
        day.isBefore(DateTime(now.year, now.month, now.day + 7))) {
      return weekdayName(day.weekday, short: true);
    }
    return dayMonth(day);
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final scheme = Theme.of(context).colorScheme;
    Widget chip(
      String field,
      String label,
      String tooltip, {
      IconData? icon,
      bool overdue = false,
    }) => Semantics(
      // Its own item, or the row's text becomes the name of the first chip.
      container: true,
      child: Tooltip(
        message: tooltip,
        child: TextFieldTapRegion(
          child: InkWell(
            key: Key('task-chip-${_task.id}-$field'),
            onTap: () => widget.onCommand(field),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: kMinTapTarget,
                minWidth: kMinTapTarget,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: kSpace4),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (icon != null)
                        Icon(
                          icon,
                          size: kIconInline,
                          color: overdue
                              ? scheme.error
                              : scheme.onSurfaceVariant,
                        ),
                      if (icon != null && label.isNotEmpty)
                        const SizedBox(width: kSpace4),
                      if (label.isNotEmpty)
                        Flexible(
                          child: Text(
                            label,
                            maxLines: 1,
                            // ponytail: narrow or scaled date labels shorten; the tooltip keeps the full value.
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: overdue
                                      ? scheme.error
                                      : scheme.onSurfaceVariant,
                                ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final loanDuration = isOpenLoan(_task) ? loanOutFor(_task, now) : null;
    final start = DateTime.tryParse(_task.runningClock?.start ?? '');
    final elapsed = _task.status == 'doing' && start != null
        ? now.difference(start)
        : Duration.zero;
    final total =
        _task.clockedTotal + (elapsed.isNegative ? Duration.zero : elapsed);
    final allSet =
        _task.priority != 'normal' &&
        _task.due != null &&
        _task.scheduled != null &&
        _task.recurrence != null;
    return Wrap(
      spacing: kSpace4,
      runSpacing: kSpace4,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.showEmpty || _task.priority != 'normal')
              chip(
                'priority',
                _task.priority == 'normal' ? '' : _task.priority,
                'Priority: ${_task.priority}',
                icon: _task.priority == 'normal' ? Icons.flag_outlined : null,
              ),
            for (final (field, date) in [
              ('due', _task.due),
              ('scheduled', _task.scheduled),
            ])
              if (widget.showEmpty || date != null)
                Flexible(
                  // An unset date needs only its icon; the set one gets the room.
                  flex: date == null ? 0 : 1,
                  child: chip(
                    field,
                    date == null
                        ? ''
                        : isOpenLoan(_task) && field == 'due'
                        ? 'due ${_date(date, now, absolute: true)}'
                        : _date(date, now),
                    '${field == 'due' ? 'Due' : 'Scheduled'}${date == null ? '' : ': $date'}',
                    icon: field == 'due'
                        ? AppIcons.calendarDate
                        : AppIcons.schedule,
                    overdue:
                        field == 'due' && isTaskOverdue(_task, isoDay(now)),
                  ),
                ),
            if (widget.showEmpty || _task.recurrence != null)
              chip(
                'repeat',
                '↻',
                'Repeat${_task.recurrence == null ? '' : ': ${_task.recurrence}'}',
              ),
            if (widget.showFieldsMenu && !widget.showEmpty && !allSet)
              chip('fields', '', 'Task options', icon: AppIcons.overflow),
          ],
        ),
        // Always there, since its menu also holds Remove task; with every
        // field set it may take the next run rather than squeeze the dates.
        if (widget.showFieldsMenu && !widget.showEmpty && allSet)
          chip('fields', '', 'Task options', icon: AppIcons.overflow),
        if (loanDuration case final Duration out)
          SizedBox(
            key: Key('task-chip-${_task.id}-time'),
            width: 88,
            child: Text(
              _loanDuration(out),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          )
        else if (!isOpenLoan(_task) &&
            (total > Duration.zero || _task.status == 'doing' && start != null))
          SizedBox(
            key: Key('task-chip-${_task.id}-time'),
            width: 88,
            child: Text(
              timerTime(total),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        if (openLabTwinOn.value && loanEquipmentIds(_task).isNotEmpty)
          ValueListenableBuilder(
            valueListenable: labResultsNotifier,
            builder: (context, results, _) {
              final result = results[_task.id];
              if (result == null) return const SizedBox.shrink();
              final state = result.stateFor(_task);
              final reason = result.reason;
              return chip(
                'lab',
                'OLT: $state',
                'OpenLabTwin: $state${state == 'refused' && reason != null ? ': $reason' : ''}',
              );
            },
          ),
      ],
    );
  }
}

String _loanDuration(Duration value) {
  if (value.inDays > 0) return 'out ${value.inDays} d';
  if (value.inHours > 0) return 'out ${value.inHours} h';
  return 'out ${value.inMinutes.clamp(0, 59)} min';
}
