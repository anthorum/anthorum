import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';

final _longLine = List.filled(40, 'column').join('_'); // 279 chars
final _source = 'Intro\n\n```\n$_longLine\n```\n\nOutro\n';

void _expectScrollingCodeBlock(WidgetTester tester) {
  final block = find.byKey(const Key('code-block-scroll'));
  expect(block, findsOneWidget);
  final scroll = tester.widget<SingleChildScrollView>(
    find.descendant(of: block, matching: find.byType(SingleChildScrollView)),
  );
  expect(scroll.scrollDirection, Axis.horizontal);
  final text = find.descendant(
    of: block,
    matching: find.byWidgetPredicate(
      (w) =>
          w is Text &&
          w.softWrap == false &&
          (w.data ?? w.textSpan?.toPlainText() ?? '').contains(_longLine),
    ),
  );
  expect(text, findsOneWidget);
}

void main() {
  testWidgets('Read view: fence is an unwrapped scrolling block (W67.C-13)', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AnthorumReadView(source: _source)),
      ),
    );
    await tester.pumpAndSettle();
    _expectScrollingCodeBlock(tester);
  });

  testWidgets('editor: same widget, source unchanged', (tester) async {
    final controller = AnthorumEditingController(
      source: _source,
      onSourceChanged: (_) {},
      onError: (e) => fail('$e'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    _expectScrollingCodeBlock(tester);
    expect(controller.document.toSource(), _source);
  });
}
