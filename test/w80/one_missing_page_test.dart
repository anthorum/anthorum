import 'package:anthorum/knowledge_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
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
