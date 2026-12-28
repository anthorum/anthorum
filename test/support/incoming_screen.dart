import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The title of the Incoming screen; the dock and More have the same word.
Finder incomingTitle() => find.widgetWithText(AppBar, 'Incoming');

/// Opens Incoming at the open day. It may show a progress spinner, which never
/// settles.
Future<void> tapIncomingOfDay(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('today-dock-incoming')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// "Asks you" is one lazy list: build the row before asking for it.
Future<void> revealInIncoming(WidgetTester tester, Finder finder) async {
  final scrollable = find.descendant(
    of: find.byKey(const ValueKey('incoming-scroll-asks')),
    matching: find.byType(Scrollable),
  );
  // The search goes down only, and the row may be above.
  if (finder.evaluate().isEmpty) {
    tester.state<ScrollableState>(scrollable).position.jumpTo(0);
    await tester.pump();
  }
  await tester.scrollUntilVisible(finder, 200, scrollable: scrollable);
  // The list grows as its rows are built, so one look can stop short.
  for (var i = 0; i < 3; i++) {
    await tester.ensureVisible(finder);
    await tester.pump();
  }
}
