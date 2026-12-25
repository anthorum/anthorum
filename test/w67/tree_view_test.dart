import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';

const _source = '''Intro

```
my-skill/
├── SKILL.md   # entry point
└── scripts/
    └── run.sh
```

Outro
''';

void main() {
  testWidgets('Read view: tree rows, toggle to text and back (W67.C-22)', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AnthorumReadView(source: _source)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tree-view')), findsOneWidget);
    expect(find.byKey(const Key('code-block-scroll')), findsNothing);
    expect(find.text('SKILL.md'), findsOneWidget);
    expect(find.text('entry point'), findsOneWidget);
    expect(find.text('run.sh'), findsOneWidget);

    await tester.tap(find.byTooltip('Show as text'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tree-view')), findsNothing);
    expect(find.byKey(const Key('code-block-scroll')), findsOneWidget);

    await tester.tap(find.byTooltip('Show as tree'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tree-view')), findsOneWidget);
  });

  testWidgets('editor: tree view, source unchanged', (tester) async {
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
    expect(find.byKey(const Key('tree-view')), findsOneWidget);
    expect(controller.document.toSource(), _source);
  });
}
