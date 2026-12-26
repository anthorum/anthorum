import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/rich_editor/block_palette.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/typst_brackets.dart';

import '../support/typst_compile.dart';

const _cases = [
  (
    'quote',
    r'''#quote(block: true, attribution: [Source])[Quote text]''',
    false,
  ),
];

String _insert(String base, bool inline, String? snippet) {
  final errors = <Object>[];
  final c = AnthorumEditingController(
    source: base,
    onSourceChanged: (_) {},
    onError: errors.add,
    onProtectedTap: (_) {},
  );
  addTearDown(c.dispose);
  c.selection = TextSelection.collapsed(offset: base.length);
  c.applyMagic(
    MagicRequest(
      action: MagicAction.block,
      kind: inline ? 'inline' : null,
      value: snippet,
    ),
  );
  expect(errors, isEmpty);
  return c.document.toSource();
}

void main() {
  for (final (id, snippet, inline) in _cases) {
    test('$id snippet is registered and round-trips the editor', () {
      expect(kBlockSnippets[id], snippet);
      final source = _insert(
        inline ? 'Text' : 'Above',
        inline,
        kBlockSnippets[id],
      );
      expect(source, startsWith(inline ? 'Text$snippet' : 'Above\n\n$snippet'));
      expect(AnthorumDocument.parse(source).toSource(), source);
    });

    testWidgets('$id snippet compiles', (tester) async {
      final source = _insert(inline ? 'Text' : 'Above', inline, snippet);
      await expectTypstCompiles(tester, '$source\n');
    });
  }

  testWidgets('Read shows the words of a quote and its source', (tester) async {
    final errors = <Object>[];
    final c = AnthorumEditingController(
      source:
          '#quote(block: true, attribution: [Mara Voss])[A garden is slow.]',
      onSourceChanged: (_) {},
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(c.dispose);
    late String shown;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            shown = c.readTextSpan(context).toPlainText();
            return const SizedBox();
          },
        ),
      ),
    );
    expect(errors, isEmpty);
    expect(shown, contains('A garden is slow. — Mara Voss'));
  });

  testWidgets('Read shows the caption of a drawn figure', (tester) async {
    final c = AnthorumEditingController(
      source:
          '#figure(\n  box({\n    for n in range(3) { text(7pt)[#n] }\n  }),\n'
          '  caption: [Petal width, in cm],\n)',
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );
    addTearDown(c.dispose);
    late String shown;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            shown = c.readTextSpan(context).toPlainText();
            return const SizedBox();
          },
        ),
      ),
    );
    expect(shown, contains('Figure: Petal width, in cm'));
    expect(shown, isNot(contains('#n')));
  });

  test('a callout shows its words without marks while editing', () {
    final document = AnthorumDocument.parse(
      '${kBlockSnippets['note']}\n\n${kBlockSnippets['tip']}',
    );
    final labels = [
      for (final block in document.blocks)
        for (final part in block.parts)
          if (part.isAtom) part.label,
    ];
    expect(labels, ['Note Text', 'Tip Text']);
  });

  test('a bracket argument is not the body of a call', () {
    expect(callBodyStart('#quote(attribution: [B])[A]'), 24);
    expect(callBodyStart('#step[A]'), 5);
    expect(callBodyStart('#figure(image("a.png"), caption: [A])'), isNull);
  });
}
