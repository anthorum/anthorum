import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/ds/kind_menu.dart';

void main() {
  testWidgets('the name opens the kinds and a choice changes it', (
    tester,
  ) async {
    var kind = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => KindRow(
              menu: KindMenu<int>(
                kinds: const [
                  (value: 1, label: 'Audio', icon: Icons.mic, key: null),
                  (value: 2, label: 'Books', icon: Icons.book, key: Key('b')),
                ],
                selected: kind,
                onSelected: (value) => setState(() => kind = value),
              ),
              actions: const [Icon(Icons.sort)],
            ),
          ),
        ),
      ),
    );
    expect(find.text('Books'), findsNothing);
    await tester.tap(find.byKey(const Key('kind-menu')));
    await tester.pumpAndSettle();
    expect(find.text('Audio'), findsNWidgets(2)); // the name and its row
    await tester.tap(find.byKey(const Key('b')));
    await tester.pumpAndSettle();
    expect(kind, 2);
    expect(find.text('Books'), findsOneWidget);
    expect(find.text('Audio'), findsNothing);
  });
}
