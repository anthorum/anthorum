import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/ds/edge_fade.dart';
import 'package:anthorum/widgets/ds/library_toolbar.dart';
import 'package:anthorum/widgets/entity_tree.dart';

void main() {
  testWidgets('the edge fades only while more of the row lies past it', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            child: EdgeFade(
              child: SingleChildScrollView(
                controller: controller,
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < 10; i++)
                      SizedBox(width: 60, child: Text('Chip $i')),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('edge-fade')), findsOneWidget);
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('edge-fade')), findsNothing);
  });

  testWidgets('on a phone the toggle scrolls after the chips (N-001)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryToolbar(
            controller: TextEditingController(),
            hintText: 'Search',
            onChanged: (_) {},
            showSearch: false,
            chips: [
              for (final label in ['People', 'Places', 'Papers', 'Articles'])
                LibraryFilterChip(
                  label: label,
                  selected: false,
                  onSelected: (_) {},
                ),
            ],
            chipsTrailing: [EntityTreeToggle(tree: false, onChanged: (_) {})],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The toggle is inside the scroller, after the last chip, so every chip
    // gets the full width before it.
    expect(
      find.descendant(
        of: find.byType(SingleChildScrollView),
        matching: find.byType(EntityTreeToggle),
      ),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.byType(EntityTreeToggle)).dx,
      greaterThan(tester.getTopRight(find.text('Articles')).dx),
    );
  });
}
