import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/reading_mode.dart';

// AU.14: system Back with Reading settings open left the reader, because the
// menu pushes no route and Back went straight to the reader's PopScope.
void main() {
  testWidgets('system Back closes Reading settings before leaving the reader', (
    tester,
  ) async {
    var exits = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ReadingMode(
          source: 'First paragraph.\n\nSecond paragraph.',
          path: null,
          fontScale: 1,
          nightMode: false,
          onExit: () => exits++,
          onPreferencesChanged: (_, _) async {},
          onProgress: (_, _) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Reading settings'));
    await tester.pumpAndSettle();
    expect(find.text('Night mode'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Night mode'), findsNothing, reason: 'menu closes');
    expect(exits, 0, reason: 'the reader stays');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(exits, 1, reason: 'a second Back leaves the reader');
  });
}
