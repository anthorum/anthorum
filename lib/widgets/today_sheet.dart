import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/ds.dart';
import 'today_dock.dart';

/// The dock of a day that is not today. An open sheet is a route of its own:
/// it draws again with each build of the page under it.
class PastDayDock extends StatefulWidget {
  const PastDayDock({
    super.key,
    required this.counts,
    required this.sections,
    required this.typing,
    required this.onIncoming,
    this.day,
  });

  final Map<TodaySection, int> counts;
  final Map<TodaySection, WidgetBuilder> sections;
  final bool typing;

  /// Opens Incoming at this day.
  final VoidCallback onIncoming;
  final DateTime? day;

  @override
  State<PastDayDock> createState() => _PastDayDockState();
}

class _PastDayDockState extends State<PastDayDock> {
  final _changes = ValueNotifier(0);

  @override
  void didUpdateWidget(PastDayDock old) {
    super.didUpdateWidget(old);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _changes.value++;
    });
  }

  @override
  void dispose() {
    _changes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.typing
      ? const SizedBox.shrink()
      : TodayDock(
          counts: widget.counts,
          onOpen: (section) => section == TodaySection.incoming
              ? widget.onIncoming()
              : showTodaySheet(
                  context,
                  day: widget.day,
                  initial: section,
                  changes: _changes,
                  sections: () => mounted ? widget.sections : const {},
                ),
        );
}

/// Opens the Today [AppSheet] with sections selected through a segmented
/// control, using [showAppSheet]. Opened from the page of another [day], it
/// carries that date. [sections] is read again each time [changes] fires, so
/// an open sheet follows the vault.
Future<void> showTodaySheet(
  BuildContext context, {
  required TodaySection initial,
  required Map<TodaySection, WidgetBuilder> Function() sections,
  Listenable? changes,
  DateTime? day,
}) {
  final available = TodaySection.values.where(sections().containsKey).toList();
  var selected = available.contains(initial) ? initial : available.first;
  // Frame: today_b_sheet, today_b_reading
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.8,
    ),
    builder: (context) => AppSheet.body(
      title: day == null || isoDay(day) == isoDay(DateTime.now())
          ? 'Today'
          : humanDate(day),
      child: StatefulBuilder(
        builder: (context, setState) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SegmentedButton<TodaySection>(
              key: const ValueKey('today-sheet-segments'),
              showSelectedIcon: false,
              segments: [
                for (final section in available)
                  ButtonSegment(
                    value: section,
                    label: Text(switch (section) {
                      TodaySection.agenda => 'Schedule',
                      TodaySection.reading => 'Reading',
                      TodaySection.incoming => 'Incoming',
                      TodaySection.refs => 'Refs',
                    }),
                  ),
              ],
              selected: {selected},
              onSelectionChanged: (selection) {
                setState(() => selected = selection.first);
              },
            ),
            Flexible(
              child: SingleChildScrollView(
                child: ListenableBuilder(
                  listenable: changes ?? const AlwaysStoppedAnimation(0),
                  // The last task may be done while the sheet is open.
                  builder: (context, _) =>
                      sections()[selected]?.call(context) ??
                      const ListTile(title: Text('Nothing left here')),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
