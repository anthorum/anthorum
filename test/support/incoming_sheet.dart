import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The title of the Incoming sheet; the dock has the same word.
Finder reviewTitle() => find.descendant(
  of: find.byType(BottomSheet),
  matching: find.text('Incoming'),
);

/// The Incoming sheet is one lazy list: build the row before asking for it.
Future<void> revealInSheet(WidgetTester tester, Finder finder) async {
  // Expand to full height first: dragging the list would otherwise move the
  // sheet before it scrolls.
  final title = reviewTitle();
  if (title.hitTestable().evaluate().isNotEmpty) {
    await tester.drag(title, const Offset(0, -800));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.descendant(
      of: find.byKey(const ValueKey('enrich-sheet-scroll')),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.ensureVisible(finder);
}
