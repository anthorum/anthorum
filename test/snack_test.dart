import 'package:anthorum/widgets/snack.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a message with a button goes by itself', (tester) async {
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              page = context;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    showSnack(
      page,
      'Queued',
      action: SnackBarAction(label: 'Open', onPressed: () {}),
    );
    await tester.pumpAndSettle();
    expect(find.text('Queued'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Queued'), findsNothing);
  });
}
