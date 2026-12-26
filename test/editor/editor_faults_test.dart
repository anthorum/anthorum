import 'dart:async';

import 'package:anthorum/rich_editor/math_view.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/typst_brackets.dart';

AnthorumEditingController _editor(String source, {List<String>? out}) {
  final editor = AnthorumEditingController(
    source: source,
    onSourceChanged: (value) => out?.add(value),
    onError: (error) => fail('$error'),
    onProtectedTap: (_) {},
  );
  addTearDown(editor.dispose);
  return editor;
}

void _type(AnthorumEditingController editor, int at, String text) {
  editor.value = TextEditingValue(
    text: editor.text.replaceRange(at, at, text),
    selection: TextSelection.collapsed(offset: at + text.length),
  );
}

List<String> _ids(AnthorumEditingController editor) => [
  for (final block in editor.document.blocks) ...[
    block.id,
    for (final part in block.parts)
      if (part.isAtom) part.id!,
  ],
];

class _HangingPainter extends MathPainter {
  int asked = 0;

  @override
  Future<MathPicture?> compile(
    String source,
    String rules,
    double size,
    Color color,
  ) {
    asked++;
    return Completer<MathPicture?>().future;
  }
}

void main() {
  test('a new table never takes the place of the table above it', () {
    const table = MagicRequest(action: MagicAction.table, rows: 2, columns: 2);
    final out = <String>[];
    final editor = _editor('First\n\nSecond\n\nThird', out: out);
    editor.selection = TextSelection.collapsed(offset: editor.text.length);
    editor.applyMagic(table);
    // The page gets shorter above the first table, so the next one is made at
    // the same count of blocks.
    while (editor.document.blocks.length > 3) {
      final start = editor.text.indexOf('\n\n');
      editor.value = TextEditingValue(
        text: editor.text.substring(start + 2),
        selection: const TextSelection.collapsed(offset: 0),
      );
    }
    editor.selection = TextSelection.collapsed(offset: editor.text.length);
    editor.applyMagic(table);
    final tables = editor.document.blocks
        .where((block) => block.isProtected)
        .toList();
    expect(tables, hasLength(2));
    expect(tables.last.id, isNot(tables.first.id));
    final before = tables.first.originalSource;
    editor.replaceProtected(tables.last.id, '#table(columns: 1, [New])');
    final after = editor.document.blocks.where((block) => block.isProtected);
    expect(after.first.originalSource, before);
    expect(after.last.originalSource, '#table(columns: 1, [New])');
  });

  test('equal chips and formulas have ids of their own', () {
    final editor = _editor(
      r'#tylog.tag("a") and $x$'
      '\n\n'
      r'#tylog.tag("a") and $x$'
      '\n\n'
      r'#strong[$y$] #strong[$y$]',
    );
    final ids = _ids(editor);
    expect(ids.toSet(), hasLength(ids.length));
    final second = editor.document.blocks[1].parts.first.id!;
    editor.replaceProtected(second, '#tylog.tag("b")');
    expect(
      editor.document.toSource(),
      startsWith(
        r'#tylog.tag("a") and $x$'
        '\n\n#tylog.tag("b")',
      ),
    );
  });

  group('Undo', () {
    test('goes on working after the clock button', () {
      final out = <String>[];
      final editor = _editor('One', out: out);
      _type(editor, 3, ' two');
      final typed = out.last;
      editor.appendTimestamp(DateTime(2026, 1, 2, 9, 30));
      expect(out.last, contains('- 09:30'));
      editor.undo();
      expect(out.last, typed);
      editor.undo();
      expect(out.last, 'One');
      editor.redo();
      expect(out.last, typed);
    });

    test('takes back only what was typed here', () {
      final out = <String>[];
      final editor = _editor('Milk\n\nBread', out: out);
      _type(editor, 4, ' cold');
      editor.takeSource(out.last.replaceFirst('Bread', 'Bread, dark'));
      editor.takeSource(out.last.replaceFirst('Bread', 'Bread, dark, two'));
      expect(editor.canUndo, isTrue);
      editor.undo();
      expect(out.last, 'Milk\n\nBread, dark, two');
      editor.redo();
      expect(out.last, 'Milk cold\n\nBread, dark, two');
      _type(editor, 0, 'Oat ');
      editor.takeSource('${out.last} loaves');
      editor.undo();
      editor.undo();
      expect(out.last, 'Milk\n\nBread, dark, two loaves');
    });

    test('keeps a hundred steps', () {
      final editor = _editor('word');
      for (var i = 0; i < 120; i++) {
        editor.selection = const TextSelection(baseOffset: 0, extentOffset: 4);
        editor.toggleBold();
      }
      var steps = 0;
      while (editor.canUndo) {
        editor.undo();
        steps++;
      }
      expect(steps, 100);
    });
  });

  group('typed text stays text', () {
    for (final (typed, source) in [
      ('see // later', r'see \// later'),
      ('a ~ b', r'a \~ b'),
      ('src/*.dart', r'src/\*.dart'),
      ('https://example.org/a//b', 'https://example.org/a//b'),
    ]) {
      test(typed, () {
        final out = <String>[];
        final editor = _editor('x', out: out);
        editor.value = TextEditingValue(
          text: typed,
          selection: TextSelection.collapsed(offset: typed.length),
        );
        expect(out.last, source);
        expect(AnthorumDocument.parse(source).visibleText, typed);
      });
    }

    for (final source in [
      'Dr.~Who said // not printed',
      r'typed \// and \~ before',
      'text /* a *note* */ goes on',
    ]) {
      test('an edit keeps $source', () {
        final out = <String>[];
        final editor = _editor(source, out: out);
        _type(editor, 0, 'A ');
        expect(out.last, 'A $source');
      });
    }
  });

  test('a quote mark in a cell does not hide the end of a table', () {
    const table =
        '#table(columns: 2, [5" pipe], [smile :)], [#link("a)b")[x]])';
    expect(inlineCallEnd('$table after', 0), table.length);
    expect(parseControlledTypst('$table\n\nNext').blocks, hasLength(2));
  });

  test('copied text has the label of every chip', () {
    final editor = _editor(
      '#tylog.tag("a") one #tylog.tag("b")\n\n#table(columns: 1, [x])\n\nend',
    );
    final document = editor.document;
    final all = document.plainText(
      TextRange(start: 0, end: document.visibleText.length),
    );
    expect(all, isNot(contains('\uFFFC')));
    for (var i = 0; i < document.visibleText.length; i++) {
      if (document.visibleText[i] == '\uFFFC') {
        expect(
          document.plainText(TextRange(start: i, end: i + 1)),
          document.labelForOffset(i),
        );
      }
    }
  });

  test('two notes with the same words keep outlines of their own', () {
    final list = AnthorumDocument.parse('- a\n  - b');
    final plain = AnthorumDocument.parse(list.visibleText);
    final lines = outlineOf(list);
    expect(outlineOf(plain), isNot(same(lines)));
    expect(outlineOf(list), same(lines));
  });

  testWidgets('Enter makes a new line while names are looked up', (
    tester,
  ) async {
    final editor = _editor('');
    final names = Completer<List<MentionSuggestion>>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: editor,
            onInsert: () async {},
            onMentionQuery: (_, _) => names.future,
          ),
        ),
      ),
    );
    final field = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(field);
    await tester.enterText(field, '@mar');
    await tester.pump(const Duration(milliseconds: 150));
    expect(editor.onAutocompleteEnter, isNull);
    names.complete(const [MentionSuggestion(id: 'm', title: 'Mar')]);
    await tester.pump();
    await tester.pump();
    expect(editor.onAutocompleteEnter, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a formula that hangs is tried again later', (tester) async {
    final painter = _HangingPainter();
    const black = Color(0xFF000000);
    final first = painter.draw(r'$x$', '', 12, black);
    await tester.pump(const Duration(seconds: 21));
    expect(await first, isNull);
    expect(painter.isDone(r'$x$', '', 12, black), isFalse);
    expect(await painter.draw(r'$y$', '', 12, black), isNull);
    expect(painter.asked, 1);
  });
}
