import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';
import 'support/rich_editor_samples.dart';

void main() {
    test('typed loan commands round trip as plain text', () {
    const source =
        '/loan out Quest 3 unit 1 to Ana Silva due friday\n/loan return Quest 3 unit 1';
    expect(AnthorumDocument.parse(source).toSource(), source);
  });

  test('exposes malformed source line for a persistent editor warning', () {
    final controller = AnthorumEditingController(
      source: '= Day\n#emph[unfinished',
      onSourceChanged: (_) {},
      onError: (_) {},
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    expect(controller.syntaxErrorLine, 2);
    controller.loadSource('= Day\nvalid text');
    expect(controller.syntaxErrorLine, isNull);
  });

  test('unclosed formatting reports its source line and blocks writes', () {
    const source = '= Day\n\nSome text\n#strong[unfinished';
    final errors = <Object>[];
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: saved.add,
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    final text = controller.text;
    controller.value = TextEditingValue(
      text: '$text!',
      selection: TextSelection.collapsed(offset: text.length + 1),
    );
    expect(saved, isEmpty);
    expect(errors.single.toString(), 'Syntax error at line 4');
  });

  test(
    'unclosed generic Typst call reports its source line and blocks writes',
    () {
      const source = '= Day\n\n#custom(\n  value: [1, 2]';
      final errors = <Object>[];
      final saved = <String>[];
      final controller = AnthorumEditingController(
        source: source,
        onSourceChanged: saved.add,
        onError: errors.add,
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      controller.value = TextEditingValue(
        text: '${controller.text}!',
        selection: TextSelection.collapsed(offset: controller.text.length + 1),
      );
      expect(saved, isEmpty);
      expect(errors.single.toString(), 'Syntax error at line 3');
    },
  );

  testWidgets('issue status metadata is hidden and edits preserve its bytes', (
    tester,
  ) async {
    const source =
        '- bug #metadata(("tylog-issue-status": "done")) #metadata(("tylog-issue-gh": 123))';
    var saved = '';
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: (s) => saved = s,
      onError: (_) {},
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
    expect(find.text('tylog-issue-status'), findsNothing);
    expect(find.text('tylog-issue-gh'), findsNothing);
    final at = controller.text.indexOf('bug') + 3;
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(at, at, '!'),
      selection: TextSelection.collapsed(offset: at + 1),
    );
    expect(
      saved,
      '- bug! #metadata(("tylog-issue-status": "done")) #metadata(("tylog-issue-gh": 123))',
    );
  });

  test('standard import is hidden and round-trips exactly', () {
    const import = '#import "/_system/tylog.typ" as tylog';
    for (final gap in ['', '\n', '\n\n', '\r\n \t\r\n']) {
      final source = '$import$gap${gap.isEmpty ? '' : 'Daily text'}';
      final document = AnthorumDocument.parse(source);
      expect(document.visibleText, gap.isEmpty ? '' : 'Daily text');
      expect(document.blocks.any((block) => block.isProtected), isFalse);
      expect(document.toSource(), source);
      if (document.visibleText.isNotEmpty) {
        document.replace(0, 0, 'Edited ');
        expect(document.toSource(), '$import${gap}Edited Daily text');
      }
    }
  });

  test('editing a long plain body preserves its Typst header', () {
    const header = '#show: tylog.note.with(id: "long", title: "Long")\n';
    final body = List<String>.generate(
      220,
      (i) => 'Plain paragraph $i. ${'x' * 200}',
    ).join('\n');
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: '$header$body',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    expect(shouldUseVirtualPlainEditor(controller), isTrue);
    expect(controller.document.prefix, header);
    expect(controller.text, body);
    expect(
      controller.document.blocks.every(
        (block) =>
            block.style == AnthorumBlockStyle.paragraph &&
            block.parts.length == 1 &&
            !block.parts.single.isAtom,
      ),
      isTrue,
    );
    final edited = '${controller.text}x';
    controller.value = TextEditingValue(
      text: edited,
      selection: TextSelection.collapsed(offset: edited.length),
    );

    expect(saved.single, startsWith(header));
    expect(AnthorumDocument.parse(saved.single).visibleText, edited);
  });

  test('editing one rich block preserves protected source byte-for-byte', () {
    final document = AnthorumDocument.parse(richSource);
    final end = document.visibleText.indexOf('?') + 1;

    document.replace(end, end, ' Хорошо.');
    final saved = document.toSource();

    expect(saved, contains('привет, как дела? Хорошо.'));
    expect(saved, contains('#custom()[Keep exactly]'));
    expect(AnthorumDocument.parse(saved).visibleText, document.visibleText);
  });

  test('constructor redirect still parses the source exactly once effectively '
      '(document and displayed text agree)', () {
    final controller = AnthorumEditingController(
      source: richSource,
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    final expected = AnthorumDocument.parse(richSource).visibleText;
    expect(controller.text, expected);
    expect(controller.document.visibleText, expected);
    expect(controller.document.visibleText, controller.text);
    expect(shouldUseVirtualPlainEditor(controller), isFalse);
  });

  // These four tests exercise the generic protected-chip boundary machinery
  // in insertNewline/_handleValue. They used to insert a task to get a chip
  // to poke at; tasks now render as editable checklist lines instead, so a
  // table (still a protected block) stands in as the chip.
  test('Enter at a protected block trailing boundary opens a paragraph', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'seed\n',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.selection = TextSelection.collapsed(
      offset: controller.text.length,
    );
    controller.applyMagic(const MagicRequest(action: MagicAction.table));

    // Mobile places the caret here: just after the chip, before the gap.
    final boundary = controller.text.indexOf('￼') + 1;
    controller.selection = TextSelection.collapsed(offset: boundary);
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(boundary, boundary, '\n'),
      selection: TextSelection.collapsed(offset: boundary + 1),
    );

    expect(controller.selection.baseOffset, boundary + 2);
    final caret = controller.selection.baseOffset;
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(caret, caret, 'x'),
      selection: TextSelection.collapsed(offset: caret + 1),
    );
    expect(controller.text, contains('￼\n\nx'));
    expect(saved.last, contains('#table('));
  });

  test('typing at a protected block trailing boundary starts a paragraph', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'seed\n',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.selection = TextSelection.collapsed(
      offset: controller.text.length,
    );
    controller.applyMagic(const MagicRequest(action: MagicAction.table));

    final boundary = controller.text.indexOf('￼') + 1;
    controller.selection = TextSelection.collapsed(offset: boundary);
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(boundary, boundary, 'x'),
      selection: TextSelection.collapsed(offset: boundary + 1),
    );

    expect(controller.text, contains('￼\n\nx'));
    expect(controller.selection.baseOffset, boundary + 3);
    expect(saved.last, contains('#table('));
  });

  test('typing at a protected block leading boundary lands above it', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'seed\n',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.selection = TextSelection.collapsed(
      offset: controller.text.length,
    );
    controller.applyMagic(const MagicRequest(action: MagicAction.table));

    // Tapping the chip line places the caret just before the chip.
    final leading = controller.text.indexOf('￼');
    controller.selection = TextSelection.collapsed(offset: leading);
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(leading, leading, 'x'),
      selection: TextSelection.collapsed(offset: leading + 1),
    );

    expect(controller.text, contains('x\n\n￼'));
    expect(controller.selection.baseOffset, leading + 1);
    expect(saved.last, contains('#table('));
  });

  test('Enter at a protected block leading boundary opens a line above', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'seed\n',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.selection = TextSelection.collapsed(
      offset: controller.text.length,
    );
    controller.applyMagic(const MagicRequest(action: MagicAction.table));

    final leading = controller.text.indexOf('￼');
    controller.selection = TextSelection.collapsed(offset: leading);
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(leading, leading, '\n'),
      selection: TextSelection.collapsed(offset: leading + 1),
    );

    // Caret stays with the chip, a writable blank line sits above it.
    expect(controller.text, contains('\n\n￼'));
    expect(controller.selection.baseOffset, leading + 2);
    expect(saved.last, contains('#table('));
  });

  test(
    'typing after loadSource ending in a protected block appends a paragraph',
    () {
      final saved = <String>[];
      final controller = AnthorumEditingController(
        source: 'seed\n',
        onSourceChanged: saved.add,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      controller.selection = TextSelection.collapsed(
        offset: controller.text.length,
      );
      controller.applyMagic(const MagicRequest(action: MagicAction.table));

      // Reload a note whose source ends with the table: the trailing empty
      // paragraph is dropped on reparse and the caret lands on the chip's end.
      controller.loadSource(saved.last.trimRight());
      expect(controller.text, endsWith('￼'));
      expect(controller.selection.baseOffset, controller.text.length);

      final caret = controller.selection.baseOffset;
      controller.value = TextEditingValue(
        text: '${controller.text}x',
        selection: TextSelection.collapsed(offset: caret + 1),
      );

      expect(controller.text, endsWith('￼\n\nx'));
      expect(saved.last, contains('#table('));
      expect(saved.last, endsWith('\n\nx'));
    },
  );

  test('deleting a protected card removes the complete source node', () {
    final controller = AnthorumEditingController(
      source: richSource,
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    final card = controller.text.indexOf('\uFFFC');

    controller.value = controller.value.copyWith(
      text: controller.text.replaceRange(card, card + 1, ''),
      selection: TextSelection.collapsed(offset: card),
    );

    expect(controller.document.toSource(), isNot(contains('#custom()')));
  });

  test('failed source validation refuses to emit destructive output', () {
    final document = AnthorumDocument.parse(richSource);
    final block = document.blocks.first;
    block
      ..parts.add(
        AnthorumInline.atom(source: '#broken[', label: 'Broken', id: 'broken'),
      )
      ..dirty = true;

    expect(document.toSource, throwsFormatException);
  });

  testWidgets('rich field renders protected source as a card', (tester) async {
    String? opened;
    final controller = AnthorumEditingController(
      source: richSource,
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
      onProtectedTap: (id) => opened = id,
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

    // The delimited custom call renders as an inline atom labelled by its
    // bracket content; tapping it still opens the protected editor.
    expect(find.text('Keep exactly'), findsOneWidget);
    await tester.tap(find.text('Keep exactly'));
    expect(opened, isNotNull);
  });

  test('an unclosed backtick still guards the # as before', () {
    // No closing backtick means no raw span, so the bare `#` must still make
    // the block protected rather than silently parsing as a call.
    final document = AnthorumDocument.parse('a `b #c');
    expect(document.blocks.single.style, AnthorumBlockStyle.protected);
  });
}
