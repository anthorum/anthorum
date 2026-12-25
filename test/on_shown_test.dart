import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/on_shown.dart';

void main() {
  testWidgets('reports an offer only after it becomes visible, once', (
    tester,
  ) async {
    // The app keeps this set (_enrichShown): a lazy list may build a row anew.
    final shown = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              const SizedBox(height: 1200),
              OnShown(
                id: 'offer',
                onShown: () {
                  if (!shown.contains('offer')) shown.add('offer');
                },
                child: const SizedBox(height: 100, child: Text('Offer')),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(shown, isEmpty);
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(shown, ['offer']);
    await tester.drag(find.byType(ListView), const Offset(0, 900));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(shown, ['offer']);
  });
}
