import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/ds/record_card.dart';

void main() {
  testWidgets('an empty first cell shows Untitled row (W66.B4)', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: RecordCard(title: '', fields: []),
        ),
      ),
    );
    expect(find.text('Untitled row'), findsOneWidget);
  });

  testWidgets('a filled title is shown as is', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: RecordCard(title: 'alpha', fields: []),
        ),
      ),
    );
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('Untitled row'), findsNothing);
  });
}
