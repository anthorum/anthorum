import 'package:anthorum/widgets/calendar_tab.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A day's journal is one row of the calendar, not two that open the same.
void main() {
  testWidgets('the journal of a day is offered once', (tester) async {
    final today = isoDay(DateTime.now());
    final index = VaultIndex(
      notesByPath: const {},
      backlinksByTarget: const {},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: CalendarTab(
            index: index,
            calendar: [
              CalendarItem(
                date: today,
                kind: CalendarItemKind.daily,
                title: today,
                notePath: 'daily/$today.typ',
              ),
            ],
            dayMarks: index.calendarDayMarks,
            onOpenPath: (_) {},
            onOpenDay: (_) {},
            onSetStatus: (_, _) async {},
            onSetField: (_, _, _) async {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Open journal $today'), findsOneWidget);
    expect(find.text(today), findsNothing);
    // The day is not empty: it has its journal.
    expect(find.text('Nothing on this day yet'), findsNothing);
  });
}
