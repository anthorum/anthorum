import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart' show kMotionDock;
import 'package:anthorum/widgets/today_dock.dart';

void main() {
  const sections = <TodaySection, String>{
    TodaySection.agenda: 'Schedule',
    TodaySection.reading: 'Reading',
    TodaySection.incoming: 'Incoming',
    TodaySection.refs: 'Refs',
  };

  Finder chip(TodaySection section) =>
      find.byKey(ValueKey('today-dock-${section.name}'));

  Future<void> pumpDock(
    WidgetTester tester, {
    Map<TodaySection, int> counts = const {},
    String? agendaNext,
    ValueChanged<TodaySection>? onOpen,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            const Expanded(child: SizedBox()),
            TodayDock(
              counts: counts,
              onOpen: onOpen ?? (_) {},
              agendaNext: agendaNext,
            ),
          ],
        ),
      ),
    ),
  );

  testWidgets('shows all section chips and their separate counts', (
    tester,
  ) async {
    await pumpDock(
      tester,
      counts: const {
        TodaySection.agenda: 5,
        TodaySection.reading: 2,
        TodaySection.incoming: 4,
        TodaySection.refs: 3,
      },
    );

    for (final entry in sections.entries) {
      expect(chip(entry.key), findsOneWidget);
      expect(
        find.descendant(of: chip(entry.key), matching: find.text(entry.value)),
        findsOneWidget,
      );
    }
    for (final entry in const <TodaySection, String>{
      TodaySection.agenda: '5',
      TodaySection.reading: '2',
      TodaySection.incoming: '4',
      TodaySection.refs: '3',
    }.entries) {
      expect(
        find.descendant(of: chip(entry.key), matching: find.text(entry.value)),
        findsOneWidget,
      );
    }
  });

  // SIM.8: a newcomer never opened More, where the number was.
  testWidgets('the first screen says in words how many questions wait', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> pump(int waiting, {double letters = 1}) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery.withClampedTextScaling(
            minScaleFactor: letters,
            child: TodayDock(
              incomingFirst: true,
              counts: {
                TodaySection.agenda: 5,
                TodaySection.reading: 2,
                TodaySection.incoming: waiting,
                TodaySection.refs: 3,
              },
              onOpen: (_) {},
            ),
          ),
        ),
      ),
    );
    await pump(1);
    expect(find.text('1 question in Incoming'), findsOneWidget);
    await pump(12, letters: 2);
    expect(find.text('12 questions in Incoming'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(chip(TodaySection.incoming)).dx,
      lessThan(tester.getTopLeft(chip(TodaySection.agenda)).dx),
    );
    await pump(0);
    expect(chip(TodaySection.incoming), findsNothing);
  });

  testWidgets('hides zero and missing section counts', (tester) async {
    await pumpDock(
      tester,
      counts: const {TodaySection.agenda: 0, TodaySection.reading: 2},
    );

    expect(chip(TodaySection.reading), findsOneWidget);
    expect(chip(TodaySection.agenda), findsNothing);
    expect(chip(TodaySection.incoming), findsNothing);
    expect(chip(TodaySection.refs), findsNothing);
  });

  testWidgets('tapping incoming calls onOpen once', (tester) async {
    final opened = <TodaySection>[];
    await pumpDock(
      tester,
      counts: const {TodaySection.incoming: 1},
      onOpen: opened.add,
    );

    await tester.tap(chip(TodaySection.incoming));
    expect(opened, [TodaySection.incoming]);
  });

  testWidgets('chips meet the 48 dp minimum tap target', (tester) async {
    await pumpDock(tester, counts: const {TodaySection.agenda: 1});

    final size = tester.getSize(chip(TodaySection.agenda));
    expect(size.height, greaterThanOrEqualTo(48));
    expect(size.width, greaterThanOrEqualTo(48));
  });

  testWidgets('shown dock is 48 dp tall for any positive counts', (
    tester,
  ) async {
    for (final counts in const [
      {
        TodaySection.agenda: 1,
        TodaySection.reading: 2,
        TodaySection.incoming: 3,
        TodaySection.refs: 4,
      },
      {TodaySection.agenda: 1},
    ]) {
      await pumpDock(tester, counts: counts);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(const ValueKey('today-dock'))).height,
        48,
      );
    }
  });

  testWidgets('empty dock has zero height and animates in and out', (
    tester,
  ) async {
    await pumpDock(tester);
    expect(find.byType(AnimatedSize), findsOneWidget);
    expect(
      tester.widget<AnimatedSize>(find.byType(AnimatedSize)).duration,
      kMotionDock,
    );
    expect(find.byKey(const ValueKey('today-dock')), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('today-dock'))).height, 0);
    for (final section in sections.keys) {
      expect(chip(section), findsNothing);
    }

    await pumpDock(tester, counts: const {TodaySection.agenda: 1});
    await tester.pump();
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const ValueKey('today-dock'))).height, 48);

    await pumpDock(tester);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const ValueKey('today-dock'))).height, 0);
  });

  testWidgets('agendaNext replaces the zero agenda count only', (tester) async {
    await pumpDock(tester, agendaNext: 'Next: Wed');
    expect(chip(TodaySection.agenda), findsOneWidget);
    expect(
      find.descendant(
        of: chip(TodaySection.agenda),
        matching: find.text('Next: Wed'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: chip(TodaySection.agenda), matching: find.text('0')),
      findsNothing,
    );

    await pumpDock(
      tester,
      counts: const {TodaySection.agenda: 2},
      agendaNext: 'Next: Wed',
    );
    expect(
      find.descendant(
        of: chip(TodaySection.agenda),
        matching: find.text('Schedule'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: chip(TodaySection.agenda), matching: find.text('2')),
      findsOneWidget,
    );
    expect(find.text('Next: Wed'), findsNothing);

    await pumpDock(tester, counts: const {TodaySection.agenda: 0});
    expect(chip(TodaySection.agenda), findsNothing);
  });
}
