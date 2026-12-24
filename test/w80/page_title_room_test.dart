import 'package:anthorum/table/list_shell.dart' show ListAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'open_page.dart';

const _title = 'Spring garden plan for the north terrace and the herb beds';

List<String> _menu(WidgetTester tester) => [
  for (final item in tester.widgetList<PopupMenuItem<ListAction>>(
    find.byType(PopupMenuItem<ListAction>),
  ))
    item.value!.label,
];

Finder _inBar(Finder finder) =>
    find.descendant(of: find.byType(AppBar), matching: finder);

void _expectReadableTitle(WidgetTester tester, {double width = 150}) {
  final title = _inBar(find.text(_title));
  expect(title, findsOneWidget);
  expect(tester.getSize(title).width, greaterThanOrEqualTo(width));
  expect(tester.widget<Text>(title).maxLines, 2);
  // Two lines are really drawn.
  expect(tester.getSize(title).height, greaterThan(30));
}

void main() {
  testWidgets('a long title is readable at 360 dp', (tester) async {
    await openPage(tester, title: _title);
    _expectReadableTitle(tester);
    expect(_inBar(find.byTooltip('Read or edit')), findsOneWidget);
    await tester.tap(find.byTooltip('Page actions'));
    await tester.pumpAndSettle();
    expect(
      _menu(tester),
      containsAll([
        'Linked pages',
        'Share as PDF',
        'Add to favorites',
        'Add a line with the time',
        'Delete page…',
      ]),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a long page shows Undo and Redo once there is an edit', (
    tester,
  ) async {
    await openPage(
      tester,
      title: _title,
      source: List.filled(200, 'paragraph').join('\n\n'),
    );
    _expectReadableTitle(tester);
    expect(_inBar(find.byTooltip('Undo')), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'edited');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // One tap undoes, and Redo stands beside it.
    await tester.tap(_inBar(find.byTooltip('Undo')));
    await tester.pumpAndSettle();
    await tester.tap(_inBar(find.byTooltip('Redo')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // With both usable the title keeps its room: Redo is in the ⋮ menu.
    await tester.enterText(find.byType(TextField).first, 'edited again');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();
    await tester.tap(_inBar(find.byTooltip('Undo')));
    await tester.pumpAndSettle();
    expect(_inBar(find.byTooltip('Undo')), findsOneWidget);
    expect(_inBar(find.byTooltip('Redo')), findsNothing);
    // Undo takes one button's room, never two.
    _expectReadableTitle(tester, width: 110);
    await tester.tap(find.byTooltip('Page actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Redo'));
    await tester.pumpAndSettle();
    expect(find.text('edited again'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
