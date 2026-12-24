import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/ds/ds.dart';
import 'package:anthorum/widgets/today_dock.dart';
import 'package:anthorum/widgets/today_sheet.dart';

const _bodies = <TodaySection, String>{
  TodaySection.agenda: 'agenda body',
  TodaySection.reading: 'reading body',
  TodaySection.incoming: 'incoming body',
  TodaySection.refs: 'refs body',
};

Map<TodaySection, WidgetBuilder> _sections({
  Iterable<TodaySection> available = TodaySection.values,
}) => {
  for (final section in available) section: (_) => Text(_bodies[section]!),
};

Widget _app({
  required TodaySection initial,
  required Map<TodaySection, WidgetBuilder> sections,
}) => MaterialApp(
  theme: anthorumTheme(Brightness.light),
  home: Scaffold(
    body: Builder(
      builder: (context) => Center(
        child: ElevatedButton(
          onPressed: () => showTodaySheet(
            context,
            initial: initial,
            sections: () => sections,
          ),
          child: const Text('Open Today'),
        ),
      ),
    ),
  ),
);

Future<void> _open(
  WidgetTester tester, {
  required TodaySection initial,
  required Map<TodaySection, WidgetBuilder> sections,
}) async {
  await tester.pumpWidget(_app(initial: initial, sections: sections));
  await tester.tap(find.text('Open Today'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('from another day it carries that date, not Today', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showTodaySheet(
              context,
              day: DateTime(2020, 12, 17),
              initial: TodaySection.refs,
              sections: _sections,
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Thu, December 17, 2020'), findsOneWidget);
    expect(find.text('Today'), findsNothing);
  });

  testWidgets('opens on the requested section with all four choices', (
    tester,
  ) async {
    await _open(tester, initial: TodaySection.incoming, sections: _sections());

    expect(find.text('Today'), findsOneWidget);
    expect(find.text('incoming body'), findsOneWidget);
    expect(find.text('agenda body'), findsNothing);
    expect(find.text('reading body'), findsNothing);
    expect(find.text('refs body'), findsNothing);
    expect(find.byKey(const ValueKey('today-sheet-segments')), findsOneWidget);
  });

  testWidgets('switches to the tapped section', (tester) async {
    await _open(tester, initial: TodaySection.incoming, sections: _sections());

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('today-sheet-segments')),
        matching: find.text('Refs'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('refs body'), findsOneWidget);
    expect(find.text('incoming body'), findsNothing);
  });

  testWidgets('shows only available sections and falls back to the first', (
    tester,
  ) async {
    await _open(
      tester,
      initial: TodaySection.agenda,
      sections: _sections(
        available: const [TodaySection.incoming, TodaySection.refs],
      ),
    );

    final segments = find.byKey(const ValueKey('today-sheet-segments'));
    expect(
      find.descendant(of: segments, matching: find.text('Incoming')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: segments, matching: find.text('Refs')),
      findsOneWidget,
    );
    expect(find.text('Agenda'), findsNothing);
    expect(find.text('incoming body'), findsOneWidget);
  });

  testWidgets('uses one scrollable for a long section body', (tester) async {
    await _open(
      tester,
      initial: TodaySection.incoming,
      sections: {
        // A plain column: the sheet itself is the one scrollable.
        TodaySection.incoming: (_) => Column(
          children: [
            for (var index = 0; index < 40; index++)
              ListTile(title: Text('Row $index')),
          ],
        ),
      },
    );

    expect(
      find.descendant(
        of: find.byType(AppSheet),
        matching: find.byType(Scrollable),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
