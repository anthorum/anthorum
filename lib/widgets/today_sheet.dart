import 'package:material_ui/material_ui.dart';

import 'date_format.dart';
import 'ds/ds.dart';
import 'today_dock.dart';

/// Opens the Today [AppSheet] with sections selected through a segmented
/// control, using [showAppSheet]. Opened from the page of another [day], it
/// carries that date.
Future<void> showTodaySheet(
  BuildContext context, {
  required TodaySection initial,
  required Map<TodaySection, WidgetBuilder> sections,
  DateTime? day,
}) {
  final available = TodaySection.values.where(sections.containsKey).toList();
  var selected = sections.containsKey(initial) ? initial : available.first;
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
                      TodaySection.agenda => 'Agenda',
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
              child: SingleChildScrollView(child: sections[selected]!(context)),
            ),
          ],
        ),
      ),
    ),
  );
}
