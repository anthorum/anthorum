import 'package:anthorum/knowledge_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('referrer colour follows theme changes', (tester) async {
    Widget screen(Brightness brightness) => MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: const TriageMissingPagesScreen(
        targets: [
          UnresolvedTarget('Fern', ['notes/Plans.typ']),
        ],
      ),
    );
    await tester.pumpWidget(screen(Brightness.light));
    await tester.pumpWidget(screen(Brightness.dark));
    final referrer = find.text('notes/Plans.typ');
    final color = tester.widget<Text>(referrer).style!.color;
    expect(
      color,
      Theme.of(tester.element(referrer)).colorScheme.onSurfaceVariant,
    );
  });
  for (final (count, title) in [
    (1, '1 missing page'),
    (2, '2 missing pages'),
  ]) {
    testWidgets('the title says "$title"', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: TriageMissingPagesScreen(
            targets: [
              for (var i = 0; i < count; i++)
                UnresolvedTarget('Fern $i', const ['notes/Plans.typ']),
            ],
          ),
        ),
      );
      expect(find.text(title), findsOneWidget);
    });
  }
}
