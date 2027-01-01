import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/controlled_editor.dart' show kHighlightNone;
import 'package:anthorum/rich_editor.dart';
import 'support/rich_editor_samples.dart';

void main() {
  test('list toggles one line, continues, and empty Enter exits', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'item',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.selection = const TextSelection.collapsed(offset: 4);

    controller.setBulletList();
    expect(controller.text, '• item');
    expect(controller.selection.baseOffset, 6);

    controller.value = const TextEditingValue(
      text: '• item\n',
      selection: TextSelection.collapsed(offset: 7),
    );
    expect(controller.text, '• item\n• ');
    expect(controller.selection.baseOffset, 9);

    controller.value = const TextEditingValue(
      text: '• item\n• \n',
      selection: TextSelection.collapsed(offset: 10),
    );
    expect(controller.text, '• item\n\n');
    expect(saved.last, '- item\n\n');

    controller.selection = const TextSelection.collapsed(offset: 2);
    controller.setBulletList();
    expect(controller.text, 'item\n\n');
    expect(saved.last, 'item\n\n');
  });

  test('collapsed Bold styles subsequently typed text', () {
    String? saved;
    final controller = AnthorumEditingController(
      source: richSource,
      onSourceChanged: (value) => saved = value,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.selection = const TextSelection.collapsed(offset: 0);

    controller.toggleBold();
    controller.value = controller.value.copyWith(
      text: 'Да ${controller.text}',
      selection: const TextSelection.collapsed(offset: 3),
    );

    expect(saved, contains('#strong[Да ]привет'));
  });

  testWidgets('format toolbar tap keeps focus and applies bold', (
    tester,
  ) async {
    String? saved;
    final controller = AnthorumEditingController(
      source: richSource,
      onSourceChanged: (value) => saved = value,
      onError: (error) => fail('$error'),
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
    await tester.tap(find.byKey(const Key('rich-journal-editor')));
    // Let the formatting dock finish sliding open before aiming at it.
    await tester.pumpAndSettle();
    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 6);

    await tester.tap(find.byTooltip('Bold'));
    await tester.pump();

    expect(saved, contains('#strong[привет]'));
    expect(find.byTooltip('Bold'), findsOneWidget);
  });

  testWidgets('insert callback restores editor focus when it completes', (
    tester,
  ) async {
    final controller = AnthorumEditingController(
      source: 'text',
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumRichEditor(
            controller: controller,
            onInsert: () async {
              FocusManager.instance.primaryFocus?.unfocus();
              await Future<void>.delayed(Duration.zero);
            },
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('rich-journal-editor')));
    await tester.pump();
    await tester.tap(find.byTooltip('Add to page'));
    await tester.pumpAndSettle();

    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
  });

  test('collapsed strike/underline/mono style subsequently typed text', () {
    void checkPrefix(
      void Function(AnthorumEditingController) toggle,
      String open,
    ) {
      String? saved;
      final controller = AnthorumEditingController(
        source: richSource,
        onSourceChanged: (value) => saved = value,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      controller.selection = const TextSelection.collapsed(offset: 0);

      toggle(controller);
      controller.value = controller.value.copyWith(
        text: 'Да ${controller.text}',
        selection: const TextSelection.collapsed(offset: 3),
      );

      expect(
        saved,
        contains(
          '$open'
          'Да ',
        ),
      );
    }

    checkPrefix((c) => c.toggleBold(), '#strong[');
    checkPrefix((c) => c.toggleItalic(), '#emph[');
    checkPrefix((c) => c.toggleStrike(), '#strike[');
    checkPrefix((c) => c.toggleUnderline(), '#underline[');
    checkPrefix((c) => c.toggleMono(), '`');
  });

  test('range toggle emits strike, underline, and mono wrappers', () {
    AnthorumEditingController controller(List<String> saved) =>
        AnthorumEditingController(
          source: richSource,
          onSourceChanged: saved.add,
          onError: (error) => fail('$error'),
          onProtectedTap: (_) {},
        );
    const word = 'привет';

    final strikeSaved = <String>[];
    final strikeController = controller(strikeSaved);
    addTearDown(strikeController.dispose);
    strikeController.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: word.length,
    );
    strikeController.toggleStrike();
    expect(strikeSaved.last, contains('#strike[привет]'));

    final underlineSaved = <String>[];
    final underlineController = controller(underlineSaved);
    addTearDown(underlineController.dispose);
    underlineController.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: word.length,
    );
    underlineController.toggleUnderline();
    expect(underlineSaved.last, contains('#underline[привет]'));

    final monoSaved = <String>[];
    final monoController = controller(monoSaved);
    addTearDown(monoController.dispose);
    monoController.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: word.length,
    );
    monoController.toggleMono();
    expect(monoSaved.last, contains('`привет`'));
  });

  test('highlight toggle applies default fill, palette sets an explicit fill, '
      'and an unknown fill round-trips verbatim', () {
    String? saved;
    final controller = AnthorumEditingController(
      source: richSource,
      onSourceChanged: (value) => saved = value,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    const word = 'привет';
    controller.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: word.length,
    );

    controller.toggleHighlight();
    expect(saved, contains('#highlight[привет]'));

    // A highlight without a colour of its own still shows, and every colour of
    // the menu changes it (PT.10: the menu has no "Default" beside Yellow).
    expect(highlightSwatchColor(''), highlightSwatchColor(kHighlightYellow));
    expect(kHighlightChoices.map((c) => c.$1), isNot(contains('')));
    for (final (fill, _) in kHighlightChoices) {
      if (fill == kHighlightNone) continue;
      controller.setHighlight(fill);
      expect(saved, contains('#highlight(fill: $fill)[привет]'));
      controller.setHighlight('');
      expect(saved, contains('#highlight[привет]'));
    }
    controller.setHighlight(null);
    expect(saved, isNot(contains('#highlight')));
    controller.toggleHighlight();

    controller.setHighlight(kHighlightGreen);
    expect(saved, contains('#highlight(fill: $kHighlightGreen)[привет]'));

    controller.toggleHighlight();
    expect(saved, contains('привет'));
    expect(saved, isNot(contains('#highlight')));

    const customFillSource = '#highlight(fill: gradient.linear(red, blue))[x]';
    expect(
      AnthorumDocument.parse(customFillSource).toSource(),
      customFillSource,
    );
  });

  test('bold, strike, and highlight combine and round-trip mono-innermost, '
      'highlight-outermost', () {
    final document = AnthorumDocument.parse('combo');
    const selection = TextSelection(baseOffset: 0, extentOffset: 5);
    document.toggle(selection, bold: true);
    document.toggle(selection, strike: true);
    document.toggle(selection, highlight: kHighlightYellow);

    final source = document.toSource();
    expect(
      source,
      '#highlight(fill: $kHighlightYellow)[#strike[#strong[combo]]]',
    );

    final reparsed = AnthorumDocument.parse(source);
    expect(reparsed.visibleText, document.visibleText);
    expect(reparsed.toSource(), source);
  });

  test(
    '== level headings round-trip verbatim and setHeading applies a chosen level',
    () {
      const source = '== Section\n\nBody text';
      final document = AnthorumDocument.parse(source);
      expect(document.toSource(), source);
      expect(document.blocks.first.headingLevel, 2);

      final saved = <String>[];
      final controller = AnthorumEditingController(
        source: 'plain text',
        onSourceChanged: saved.add,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      controller.selection = const TextSelection.collapsed(offset: 0);

      controller.setHeading(level: 3);
      expect(saved.last, startsWith('=== '));
    },
  );

  test('setNumberedList emits a + prefixed line', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'item',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.selection = const TextSelection.collapsed(offset: 4);

    controller.setNumberedList();
    expect(controller.text, '1. item');
    expect(saved.last, startsWith('+ '));
  });

  test('clearFormatting over a bold+italic selection produces plain text', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: '#strong[#emph[x]]',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 1);

    controller.clearFormatting();

    expect(saved.last, 'x');
  });

  testWidgets('long-press on Heading 1 shows a level menu and applies H2', (
    tester,
  ) async {
    String? saved;
    final controller = AnthorumEditingController(
      source: richSource,
      onSourceChanged: (value) => saved = value,
      onError: (error) => fail('$error'),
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
    await tester.tap(find.byKey(const Key('rich-journal-editor')));
    // Let the formatting dock finish sliding open before aiming at it.
    await tester.pumpAndSettle();
    controller.selection = const TextSelection.collapsed(offset: 0);

    await tester.tap(find.byTooltip('More formatting'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dock-more-heading')));
    await tester.pumpAndSettle();

    expect(find.text('Heading 2'), findsOneWidget);
    await tester.tap(find.text('Heading 2'));
    await tester.pumpAndSettle();

    expect(saved, contains('== '));
  });

  testWidgets('toolbar keeps its button order after the loop rewrite', (
    tester,
  ) async {
    // Wide surface so the horizontal ListView builds every button, not just
    // the ones that would fit on a phone.
    tester.view.physicalSize = const Size(3000, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = AnthorumEditingController(
      source: richSource,
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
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

    // The toolbar only exists while the field has focus.
    await tester.tap(find.byType(EditableText).first);
    await tester.pumpAndSettle();

    // The uniform buttons are emitted by two loops around the highlight
    // button; this pins the on-screen order so a future merge of those loops
    // cannot silently reshuffle the toolbar.
    final tooltips = tester
        .widgetList<Tooltip>(find.byType(Tooltip))
        .map((t) => t.message)
        .toList();
    expect(
      tooltips,
      // About five tools, then More (desktop persona round 2026-12-17).
      // Phones keep Indent/Outdent in the row (W48.15): no Tab key.
      containsAllInOrder(<String>[
        'Add to page',
        'Undo',
        'Indent',
        'Outdent',
        'Bold',
        'Bulleted list',
        'More formatting',
      ]),
    );
    for (final moved in ['Redo', 'Strikethrough', 'Clear formatting']) {
      expect(tooltips, isNot(contains(moved)));
    }

    await tester.tap(find.byTooltip('More formatting'));
    await tester.pumpAndSettle();
    for (final id in [
      'redo',
      'italic',
      'heading',
      'underline',
      'strike',
      'mono',
      'highlight',
      'colors',
      'numbered',
      'clear',
    ]) {
      expect(find.byKey(Key('dock-more-$id')), findsOneWidget, reason: id);
    }
  });

  testWidgets('desktop dock: undo, heading, bold, italic, list, more', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final controller = AnthorumEditingController(
      source: richSource,
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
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
    await tester.tap(find.byType(EditableText).first);
    await tester.pumpAndSettle();
    final tooltips = tester
        .widgetList<Tooltip>(find.byType(Tooltip))
        .map((t) => t.message)
        .toList();
    expect(
      tooltips,
      containsAllInOrder(<String>[
        'Add to page',
        'Undo',
        'Heading 1',
        'Bold (Ctrl+B)',
        'Italic (Ctrl+I)',
        'Bulleted list',
        'More formatting',
      ]),
    );
    expect(tooltips, isNot(contains('Indent')));
    await tester.tap(find.byTooltip('More formatting'));
    await tester.pumpAndSettle();
    expect(find.text('Indent (Tab)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('dock-more-clear')));
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });
}
