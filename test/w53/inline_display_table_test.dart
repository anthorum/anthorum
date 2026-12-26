import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';

const _ptSource = '''intro

#table(columns: 2,
  table.header([Навык], [Проверка]),
  [#strong[Грамматика]], [ok],
)

end''';

const _plainSource = '#table(columns: 2, [*Name*], [*Qty*], [apples], [3])';

AnthorumEditingController _controller(
  String source, {
  void Function(String)? onProtectedTap,
}) => AnthorumEditingController(
  source: source,
  onSourceChanged: (_) {},
  onError: (_) {},
  onProtectedTap: onProtectedTap ?? (_) {},
);

String _tableId(AnthorumEditingController controller) => controller
    .document
    .blocks
    .firstWhere(
      (block) =>
          block.isProtected &&
          block.originalSource.trimLeft().startsWith('#table('),
    )
    .id;

Future<void> _pumpEditor(
  WidgetTester tester,
  AnthorumEditingController controller,
) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: AnthorumRichEditor(controller: controller, onInsert: () async {}),
    ),
  ),
);

void main() {
  testWidgets('PT table renders inline and taps its protected block', (
    tester,
  ) async {
    final tappedIds = <String>[];
    final controller = _controller(_ptSource, onProtectedTap: tappedIds.add);
    addTearDown(controller.dispose);

    await _pumpEditor(tester, controller);

    expect(find.byType(Table), findsOneWidget);
    expect(find.text('Грамматика', findRichText: true), findsOneWidget);
    expect(find.text('Навык', findRichText: true), findsOneWidget);
    expect(find.text('Special block (code)', findRichText: true), findsNothing);

    await tester.tap(find.byType(Table));
    expect(tappedIds, [_tableId(controller)]);
  });

  testWidgets('plain W49 table still renders inline', (tester) async {
    final controller = _controller(_plainSource);
    addTearDown(controller.dispose);

    await _pumpEditor(tester, controller);

    expect(find.byType(Table), findsOneWidget);
    expect(find.text('Name', findRichText: true), findsOneWidget);
    expect(find.text('Qty', findRichText: true), findsOneWidget);
    expect(find.text('Special block (code)', findRichText: true), findsNothing);
  });

  testWidgets('model table header and footer render in row order', (
    tester,
  ) async {
    final controller = _controller(
      '#table(columns: 2, table.header([*Name*], [*Qty*]), [apples], '
      '[#strong[3]], table.footer([Total], [3]))',
    );
    addTearDown(controller.dispose);

    await _pumpEditor(tester, controller);

    expect(find.byType(Table), findsOneWidget);
    expect(find.text('apples', findRichText: true), findsOneWidget);
    expect(find.text('3', findRichText: true), findsNWidgets(2));
    expect(find.text('Special block (code)', findRichText: true), findsNothing);
    expect(
      tester.getTopLeft(find.text('Total', findRichText: true)).dy,
      greaterThan(
        tester.getTopLeft(find.text('apples', findRichText: true)).dy,
      ),
    );
    expect(find.bySemanticsLabel('Table, 3 rows'), findsOneWidget);
  });

  testWidgets('colspan keeps covered cells blank', (tester) async {
    final controller = _controller(
      '#table(columns: 2, [a], [b], table.cell(colspan: 2)[wide])',
    );
    addTearDown(controller.dispose);

    await _pumpEditor(tester, controller);

    expect(find.byType(Table), findsOneWidget);
    expect(find.text('wide', findRichText: true), findsOneWidget);
    expect(find.text('Special block (code)', findRichText: true), findsNothing);
    expect(find.bySemanticsLabel('Table, 2 rows'), findsOneWidget);
  });

  // FR recheck 2026-12-03 (A24): a divider ran through a merged cell.
  testWidgets('merged cells draw no edge inside their span', (tester) async {
    final controller = _controller(
      '#table(columns: 3, table.cell(colspan: 2)[wide], [x], '
      'table.cell(rowspan: 2)[tall], [b], [c], [d], [e])',
    );
    addTearDown(controller.dispose);

    await _pumpEditor(tester, controller);

    Border edges(String text) {
      final box = tester.widget<DecoratedBox>(
        find
            .ancestor(
              of: find.text(text, findRichText: true),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      return (box.decoration as BoxDecoration).border! as Border;
    }

    expect(edges('wide').right, BorderSide.none);
    expect(edges('wide').bottom, isNot(BorderSide.none));
    expect(edges('tall').bottom, BorderSide.none);
    expect(edges('tall').right, isNot(BorderSide.none));
    expect(edges('b').right, isNot(BorderSide.none));
  });

  testWidgets('stroke argument without columns still draws a table', (
    tester,
  ) async {
    final controller = _controller('#table(stroke: none, [a])');
    addTearDown(controller.dispose);

    await _pumpEditor(tester, controller);

    expect(find.byType(Table), findsOneWidget);
    expect(find.text('a', findRichText: true), findsOneWidget);
  });

  testWidgets('table after a list marker draws inline', (tester) async {
    final controller = _controller('- #table(columns: 1, [a], [b])');
    addTearDown(controller.dispose);

    await _pumpEditor(tester, controller);

    expect(find.byType(Table), findsOneWidget);
    expect(find.text('a', findRichText: true), findsOneWidget);
    expect(find.text('b', findRichText: true), findsOneWidget);
  });

  testWidgets('table rejected by the model stays a custom Typst chip', (
    tester,
  ) async {
    final controller = _controller('#table(columns: 2, ..rows)');
    addTearDown(controller.dispose);

    await _pumpEditor(tester, controller);

    expect(find.byType(Table), findsNothing);
    // The block keeps the label the editor gives every table block.
    expect(find.text('Table', findRichText: true), findsOneWidget);
  });

  testWidgets('header cells are bold and body cells are lighter', (
    tester,
  ) async {
    final controller = _controller(_plainSource);
    addTearDown(controller.dispose);

    await _pumpEditor(tester, controller);

    TextStyle styleOf(String text) => tester
        .widget<RichText>(find.text(text, findRichText: true))
        .text
        .style!;
    final nameStyle = styleOf('Name');
    final qtyStyle = styleOf('Qty');
    final bodyStyle = styleOf('apples');
    expect(nameStyle.fontWeight, anyOf(FontWeight.w700, qtyStyle.fontWeight));
    expect(qtyStyle.fontWeight, isNotNull);
    expect(
      (bodyStyle.fontWeight ?? FontWeight.w400).value,
      lessThan(qtyStyle.fontWeight!.value),
    );
  });

  testWidgets('drawn table tap reports its protected block id', (tester) async {
    final tappedIds = <String>[];
    final controller = _controller(_plainSource, onProtectedTap: tappedIds.add);
    addTearDown(controller.dispose);

    await _pumpEditor(tester, controller);
    await tester.tap(find.byType(Table));

    expect(tappedIds, [_tableId(controller)]);
  });

  testWidgets('wide inline table wraps inside the note width', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    const longSentence =
        'The research team carefully reviewed every observation from the field '
        'before preparing a clear summary for colleagues who could not attend '
        'the meeting and needed enough detail to understand the decisions made '
        'during the discussion.';
    final controller = _controller(
      '#table(columns: 3, [*Name*], [*Role*], [*Notes*], [Ana], [PhD], '
      '[$longSentence])',
    );
    addTearDown(controller.dispose);

    await _pumpEditor(tester, controller);

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(Table)).width, lessThanOrEqualTo(360));
    expect(
      find.ancestor(
        of: find.byType(Table),
        matching: find.byWidgetPredicate(
          (w) =>
              w is SingleChildScrollView &&
              w.scrollDirection == Axis.horizontal,
        ),
      ),
      findsNothing,
    );
    expect(
      find.textContaining(
        'The research team carefully reviewed every',
        findRichText: true,
      ),
      findsOneWidget,
    );
  });

  testWidgets('a narrow column never breaks a short word (T87)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    const longSentence =
        // The test font is a 14 dp square per letter: keep the words short so
        // the longest words of all columns fit the note width.
        'The team read all of the pages from the field and then wrote a long '
        'plain summary for the rest of the group to see';
    final controller = _controller(
      '#table(columns: 3, [*Name*], [*Role*], [*Notes*], [Azevedo], [Ok], '
      '[$longSentence], [Ok], [Ok], [$longSentence])',
    );
    addTearDown(controller.dispose);

    await _pumpEditor(tester, controller);

    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.text('Azevedo', findRichText: true)).height,
      tester.getSize(find.text('Ok', findRichText: true).first).height,
    );
    expect(tester.getSize(find.byType(Table)).width, lessThanOrEqualTo(360));
  });

  testWidgets('a header-group cell is bold without markup', (tester) async {
    final controller = _controller(
      '#table(columns: 2, table.header([Head], [Qty]), [apples], [3])',
    );
    addTearDown(controller.dispose);

    await _pumpEditor(tester, controller);

    int weight(String text) =>
        (tester
                    .widget<RichText>(find.text(text, findRichText: true))
                    .text
                    .style!
                    .fontWeight ??
                FontWeight.w400)
            .value;
    expect(weight('Head'), greaterThan(weight('apples')));
  });
}
