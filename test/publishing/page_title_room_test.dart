import 'package:anthorum_ui/table/list_shell.dart' show ListAction;
import 'package:anthorum_ui/ds/page_header.dart' show BarTitle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/open_page.dart';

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

  testWidgets('Processing leaves the bar while Undo is there', (tester) async {
    await openPage(
      tester,
      title: _title,
      source: List.filled(200, 'paragraph').join('\n\n'),
      files: {
        '_system/jobs/articles/one.json':
            '{"status":"queued","url":"https://example.org/fern"}',
      },
    );
    expect(_inBar(find.byTooltip('Processing · 1')), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'edited');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();
    expect(_inBar(find.byTooltip('Undo')), findsOneWidget);
    expect(_inBar(find.byTooltip('Processing · 1')), findsNothing);
    await tester.tap(find.byTooltip('Page actions'));
    await tester.pumpAndSettle();
    expect(_menu(tester), contains('Processing · 1'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a word wider than the bar makes the title smaller', (
    tester,
  ) async {
    Future<Text> title(String text) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 160,
              child: DefaultTextStyle(
                style: const TextStyle(fontSize: 20),
                child: BarTitle(text),
              ),
            ),
          ),
        ),
      );
      return tester.widget<Text>(find.text(text));
    }

    // The test font is as wide as it is high: 8 letters fit, 10 do not.
    expect((await title('Wild fern and ivy')).style!.fontSize, 20);
    final smaller = (await title('Terrariums and ivy')).style!.fontSize!;
    expect(smaller, lessThan(16.1));
    expect(smaller, greaterThan(14));
  });
}
