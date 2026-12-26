import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';
import '../support/temp_dir.dart';

void main() {
  AnthorumEditingController backspaceController(
    String source,
    List<Object> errors,
  ) => AnthorumEditingController(
    source: source,
    onSourceChanged: (_) {},
    onError: errors.add,
    onProtectedTap: (_) {},
  );

  test('indenting a list item persists as a nested Typst list', () async {
    final errors = <Object>[];
    final sources = <String>[];
    final controller = AnthorumEditingController(
      source: '- a\n- b',
      onSourceChanged: sources.add,
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    // Two spaces typed after the `•` glyph of "b" (visible `• b` -> `•   b`).
    final caret = controller.text.indexOf('b');
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(caret, caret, '  '),
      selection: TextSelection.collapsed(offset: caret + 2),
    );
    expect(errors, isEmpty);
    expect(controller.text, '• a\n  • b');
    expect(sources.last, '- a\n  - b');
    final dir = await Directory.systemTemp.createTemp('indent_nested_');
    addTearDown(() => deleteTempDir(dir));
    final file = File('${dir.path}/nested.typ')
      ..writeAsStringSync(sources.last);
    final compiled = Process.runSync('typst', [
      'compile',
      file.path,
      '${dir.path}/nested.pdf',
    ]);
    expect(compiled.exitCode, 0, reason: '${compiled.stderr}');
  });

  test('a paragraph line starting with a list marker round-trips (paste)', () {
    // Pasting "- item" lands as a paragraph; without escaping it re-parses as a
    // list, fails toSource validation, and the edit reverts.
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'note',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    const pasted = '\n\n- one\n- two';
    controller.value = TextEditingValue(
      text: 'note$pasted',
      selection: TextSelection.collapsed(offset: 'note$pasted'.length),
    );
    expect(controller.text, 'note\n\n- one\n- two');
    // A trailing newline (Enter) still applies rather than being reverted.
    controller.value = TextEditingValue(
      text: '${controller.text}\n',
      selection: TextSelection.collapsed(offset: controller.text.length + 1),
    );
    expect(controller.text, 'note\n\n- one\n- two\n');
    expect(saved.last, contains('\\- one'));
  });

  test('Enter in the middle of a numbered list renumbers, not reverts', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: '+ a\n+ b',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    expect(controller.text, '1. a\n2. b');
    final at = controller.text.indexOf('1. a') + '1. a'.length;
    controller.selection = TextSelection.collapsed(offset: at);
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(at, at, '\n'),
      selection: TextSelection.collapsed(offset: at + 1),
    );
    expect(controller.text, '1. a\n2. \n3. b');
    expect(saved.last, '+ a\n+ \n+ b');
  });

  testWidgets('a later long link in a timeline list also stays on its time', (
    tester,
  ) async {
    // Phone bug 2026-12-15: every long link after the first chip of a
    // timeline list dropped whole below its "• 00:30", because the fit
    // check gave up when an earlier line of the block held a chip.
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const first = 'Linked references start collapsed';
    const second = 'Android updates itself from GitHub releases';
    final controller = AnthorumEditingController(
      source:
          '- 00:25 #tylog.ref-note("a")[$first]\n'
          '- 00:30 #tylog.ref-note("b")[$second]',
      onSourceChanged: (_) {},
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
    await tester.pump();
    final editable = tester
        .state<EditableTextState>(find.byType(EditableText).first)
        .renderEditable;
    final at = controller.text.indexOf('00:30');
    final time = editable
        .getBoxesForSelection(
          TextSelection(baseOffset: at, extentOffset: at + 5),
        )
        .first
        .toRect()
        .shift(editable.localToGlobal(Offset.zero));
    final labelRect = tester.getRect(find.text(second));
    expect(labelRect.top, lessThan(time.top + 8));
    expect(labelRect.left, greaterThan(time.right));
    expect(labelRect.right, lessThanOrEqualTo(400));
  });

  test('Typst shorthand and lists render richly and serialize safely', () {
    final document = AnthorumDocument.parse(
      '*bold* and _italic_\n\n- one\n- two',
    );
    expect(document.visibleText, 'bold and italic\n\n• one\n• two');

    final one = document.visibleText.indexOf('one');
    document.replace(one, one + 3, 'ONE');

    expect(document.toSource(), '*bold* and _italic_\n\n- ONE\n- two');
  });

  testWidgets('a pasted list becomes a list, not an escaped paragraph', (
    tester,
  ) async {
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    Future<String> paste(String source, String clipboard) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? <String, dynamic>{'text': clipboard}
            : null,
      );
      var saved = '';
      final controller = AnthorumEditingController(
        source: source,
        onSourceChanged: (value) => saved = value,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      controller.selection = TextSelection.collapsed(
        offset: controller.text.length,
      );
      await controller.paste();
      return saved;
    }

    const dialogue =
        '- Reception #pt-audio\n  - Me: Hi [Carlos]\n  - Carlos: Yes.\n';
    final saved = await paste('note', dialogue);
    expect(
      saved,
      contains(
        '- Reception \\#pt-audio\n  - Me: Hi \\[Carlos\\]\n  - Carlos: Yes.',
      ),
    );
    expect(saved, isNot(contains('\\-')));
    expect(AnthorumDocument.parse(saved).toSource(), saved);
    expect(await paste('note', '1. one\n2. two'), contains('+ one\n+ two'));
    const plusBullets =
        '+ First item\n'
        '+ Second item\n'
        '+ Third item\n'
        '    - Indented item\n'
        '    - Indented item\n'
        '+ Fourth item';
    const convertedBullets =
        '- First item\n'
        '- Second item\n'
        '- Third item\n'
        '    - Indented item\n'
        '    - Indented item\n'
        '- Fourth item';
    final converted = await paste('note', plusBullets);
    expect(converted, contains(convertedBullets));
    expect(converted, isNot(contains('\\+')));
    expect(converted, isNot(contains('+ First')));
    // Not only list items: pasted as text, as before.
    expect(await paste('note', 'intro\n- one'), contains('\\- one'));
  });

  test('Enter at the end of a paragraph before another block adds a blank line '
      'without reverting (trailing-newline round-trip)', () {
    // A note whose paragraphs sit between blocks (a bullet list above, more
    // paragraphs below with escaped "- " lines). Pressing Enter at the end of
    // the middle paragraph used to serialize to 3+ newlines, which Typst
    // collapses on reparse, so toSource validation reverted the edit — the
    // "can't type a new line after pasting a list" bug.
    const source =
        '- list 01\n- list 02\n\n'
        'tqwe\n\n'
        'Do we need it? Yes — keep it.\n'
        '\\- pubspec references it: adaptive\\_icon\\_foreground: "x".\n'
        '\\- Both are committed in the v0.1.0+71 release.';
    final saved = <String>[];
    final errors = <Object>[];
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: saved.add,
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    final caret = controller.text.indexOf('tqwe') + 'tqwe'.length;
    controller.selection = TextSelection.collapsed(offset: caret);
    final before = controller.text.length;
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(caret, caret, '\n'),
      selection: TextSelection.collapsed(offset: caret + 1),
    );

    expect(errors, isEmpty, reason: 'newline must not revert');
    expect(controller.text.length, before + 1, reason: 'newline applied');

    // Typing on the freshly opened line persists (it becomes real content).
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(caret + 1, caret + 1, 'z'),
      selection: TextSelection.collapsed(offset: caret + 2),
    );
    expect(errors, isEmpty);
    expect(controller.document.visibleText, contains('tqwe\nz'));
  });

  // Backspace at the start of a block deletes the inter-block separator (which
  // no block owns) — it must merge into the previous block instead of silently
  // reverting ("can't delete the blank line / merge up before a paragraph").
  test(
    'backspace before a paragraph after a bullet list merges it into the list',
    () {
      final errors = <Object>[];
      final c = backspaceController('- a\n- b\n\nt\n\n', errors);
      addTearDown(c.dispose);

      final caret = c.text.indexOf('\n\nt') + 2; // just before the standalone t
      c.selection = TextSelection.collapsed(offset: caret);
      final before = c.text.length;
      c.value = TextEditingValue(
        text: c.text.replaceRange(caret - 1, caret, ''),
        selection: TextSelection.collapsed(offset: caret - 1),
      );

      expect(errors, isEmpty, reason: 'no revert');
      expect(c.text.length, lessThan(before), reason: 'the blank line is gone');
      // "t" became a third list item; the note round-trips.
      expect(c.document.visibleText, contains('• b\n• t'));
    },
  );

  // Backspace at the start of a line, or Delete at the end of the one before,
  // joins the text without that line's bullet or number.
  for (final (name, source, before, shown, saved) in [
    (
      'a list after a heading',
      '== Lists\n- first\n- second',
      '• first',
      'Listsfirst\n\n• second',
      null,
    ),
    (
      'a list after a paragraph',
      'alpha\n\n- first\n- second',
      '• first',
      'alpha\nfirst\n\n• second',
      null,
    ),
    (
      'a list after a list',
      '- a\n- b\n\n- c\n- d',
      '• c',
      '• a\n• bc\n• d',
      '- a\n- bc\n- d',
    ),
    (
      'an item',
      '- first\n- second\n- third',
      '• second',
      '• firstsecond\n• third',
      '- firstsecond\n- third',
    ),
    (
      'a nested item',
      '- first\n  - inner\n- third',
      '  • inner',
      '• firstinner\n• third',
      '- firstinner\n- third',
    ),
    (
      'a numbered item',
      '+ one\n+ two\n+ three',
      '2. two',
      '1. onetwo\n2. three',
      '+ onetwo\n+ three',
    ),
    (
      'a numbered list after a heading',
      '== Steps\n+ one\n+ two',
      '1. one',
      'Stepsone\n\n1. two',
      null,
    ),
  ]) {
    test('joining $name drops the joined marker', () {
      final errors = <Object>[];
      final c = backspaceController(source, errors);
      addTearDown(c.dispose);
      final original = c.text;
      final at = c.text.indexOf(before);
      // The newline in front of the line: Backspace there, Delete before it.
      c.selection = TextSelection.collapsed(offset: at);
      c.value = TextEditingValue(
        text: c.text.replaceRange(at - 1, at, ''),
        selection: TextSelection.collapsed(offset: at - 1),
      );

      expect(errors, isEmpty);
      expect(c.text, shown);
      final written = c.document.toSource();
      if (saved != null) expect(written, saved);
      expect(written, isNot(contains('•')));
      expect(AnthorumDocument.parse(written).visibleText, shown);
      c.undo();
      expect(c.text, original);
    });
  }

  test('backspace before a paragraph after a paragraph merges the two', () {
    final errors = <Object>[];
    final c = backspaceController('alpha\n\nbeta', errors);
    addTearDown(c.dispose);

    final caret = c.text.indexOf('beta');
    c.selection = TextSelection.collapsed(offset: caret);
    c.value = TextEditingValue(
      text: c.text.replaceRange(caret - 1, caret, ''),
      selection: TextSelection.collapsed(offset: caret - 1),
    );

    expect(errors, isEmpty);
    expect(c.document.visibleText, 'alpha\nbeta');
  });

  // Option 1 (accept-and-resync): the audit's whole boundary-edit revert class.
  test('Enter at the end of a heading no longer reverts', () {
    final errors = <Object>[];
    final c = backspaceController('= Title\n\nbody', errors);
    addTearDown(c.dispose);
    final end = c.document.blocks.first.visibleText.length; // end of heading
    c.selection = TextSelection.collapsed(offset: end);
    final before = c.text.length;
    c.value = TextEditingValue(
      text: c.text.replaceRange(end, end, '\n'),
      selection: TextSelection.collapsed(offset: end + 1),
    );
    expect(errors, isEmpty, reason: 'no revert');
    expect(c.text.length, greaterThan(before), reason: 'a new line opened');
  });

  test(
    'Backspace before a paragraph after a heading merges into the heading',
    () {
      final errors = <Object>[];
      final c = backspaceController('= Title\n\nbody', errors);
      addTearDown(c.dispose);
      final at = c.text.indexOf('body');
      c.selection = TextSelection.collapsed(offset: at);
      c.value = TextEditingValue(
        text: c.text.replaceRange(at - 1, at, ''),
        selection: TextSelection.collapsed(offset: at - 1),
      );
      expect(errors, isEmpty);
      expect(c.document.visibleText, 'Titlebody');
    },
  );

  test('typing before a list glyph resyncs instead of reverting', () {
    final errors = <Object>[];
    final c = backspaceController('- a\n- b', errors);
    addTearDown(c.dispose);
    c.selection = const TextSelection.collapsed(offset: 0);
    c.value = TextEditingValue(
      text: c.text.replaceRange(0, 0, 'x'),
      selection: const TextSelection.collapsed(offset: 1),
    );
    expect(errors, isEmpty, reason: 'accepted via resync');
    expect(c.document.visibleText, contains('x')); // char preserved
    // Still a well-formed document that round-trips.
    expect(
      AnthorumDocument.parse(c.document.toSource(validate: false)).visibleText,
      c.document.visibleText,
    );
  });

  test('multiline selection converts every line to a bullet list', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'a\nb\nc',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: controller.text.length,
    );
    controller.setBulletList();

    expect(controller.text, '• a\n• b\n• c');
    expect(saved.last, '- a\n- b\n- c');
  });

  test(
    'multiline selection across blocks converts each block to its own list',
    () {
      final saved = <String>[];
      final controller = AnthorumEditingController(
        source: 'a\nb\n\nc',
        onSourceChanged: saved.add,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);

      controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: controller.text.length,
      );
      controller.setBulletList();

      expect(controller.text, '• a\n• b\n\n• c');
      expect(saved.last, '- a\n- b\n\n- c');
    },
  );

  test('multiline numbered conversion numbers lines sequentially', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'a\nb\nc',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: controller.text.length,
    );
    controller.setNumberedList();

    expect(controller.text, '1. a\n2. b\n3. c');
    expect(saved.last, '+ a\n+ b\n+ c');
  });

  test('partial multiline selection converts only touched lines', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'a\nb\nc\nd',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    // Select from within line b to within line c
    final lineALength = 'a'.length;
    final lineBStart = lineALength + 1; // +1 for \n
    final lineBLength = 'b'.length;
    final lineCStart = lineBStart + lineBLength + 1; // +1 for \n
    final lineCLength = 'c'.length;
    final selectionEnd = lineCStart + lineCLength; // end of line c

    controller.selection = TextSelection(
      baseOffset: lineBStart,
      extentOffset: selectionEnd,
    );
    controller.setBulletList();

    // Line a unchanged, lines b-c bulleted, line d unchanged. Restyling
    // splits the paragraph, so the splits become their own blocks (blank-line
    // separators) — same semantics as the single-line setBlockStyle splits.
    expect(controller.text, 'a\n\n• b\n• c\n\nd');
    expect(saved.last, 'a\n\n- b\n- c\n\nd');
  });

  test('collapsed caret still converts a single line', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'a\nb\nc',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    // Collapsed caret in line b
    final lineALength = 'a'.length;
    final lineBStart = lineALength + 1;
    controller.selection = TextSelection.collapsed(offset: lineBStart);

    controller.setBulletList();

    // Only line b bulleted; the split lines become their own blocks (existing
    // single-line setBlockStyle semantics, pinned by the earlier toggle test).
    expect(controller.text, 'a\n\n• b\n\nc');
    expect(saved.last, 'a\n\n- b\n\nc');
  });
}
