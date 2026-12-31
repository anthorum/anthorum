import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/add_to_note_sheet.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';
import 'support/rich_editor_samples.dart';

void main() {
  test('Time inserts at the cursor in source and rich editors', () {
    expect(localTime(DateTime(2026, 10, 5, 9, 7)), '09:07');
    const request = MagicRequest(action: MagicAction.time, value: '09:07');
    final edit = applyMagicEdit(
      'ab',
      const TextSelection.collapsed(offset: 1),
      request,
    );
    expect(edit.text, 'a09:07b');
    expect(edit.selection.baseOffset, 6);
    final controller = AnthorumEditingController(
      source: 'ab',
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.selection = const TextSelection.collapsed(offset: 1);
    controller.applyMagic(request);
    expect(controller.text, 'a09:07b');
    expect(controller.selection.baseOffset, 6);
    expect(kMoreForWriting.keys, contains(MagicAction.time));
    for (final alias in ['time', 'now', 'current time']) {
      expect(magicActionMatches(MagicAction.time, alias), isTrue);
    }
    for (final alias in ['image', 'photo', 'picture']) {
      expect(magicActionMatches(MagicAction.photo, alias), isTrue);
    }
  });

  test(
    'timestamp capture keeps unsaved rich content and ends at the new line',
    () {
      final changes = <String>[];
      final controller = AnthorumEditingController(
        source: '#show: tylog.note.with(id: "today", kind: "daily")\nOriginal',
        onSourceChanged: changes.add,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      controller.value = const TextEditingValue(
        text: 'Unsaved',
        selection: TextSelection.collapsed(offset: 7),
      );
      changes.clear();
      controller.appendTimestamp(DateTime(2026, 10, 5, 9, 7));
      expect(changes, hasLength(1));
      expect(changes.single, contains('09:07'));
      expect(changes.single, contains('id: "today"'));
      expect(controller.text, 'Unsaved\n\n• 09:07 \n');
      // The caret ends the new item, ready to type.
      expect(controller.selection.baseOffset, controller.text.length - 1);
      expect(controller.document.toSource(), contains('id: "today"'));
      controller.appendTimestamp(DateTime(2026, 10, 5, 9, 8));
      expect(controller.text, 'Unsaved\n\n• 09:08 \n');
    },
  );

  group('timestamp', () {
    test('places caret in the timestamp before Reading', () {
      final controller = AnthorumEditingController(
        source: 'Text\n\n== Reading\n\nBook',
        onSourceChanged: (_) {},
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      controller.appendTimestamp(DateTime(2026, 10, 5, 9, 38));
      expect(
        controller.selection.baseOffset,
        controller.text.indexOf('09:38') + 6,
      );
    });
    String stamp(String body) {
      final controller = AnthorumEditingController(
        source: '${richSource.trimRight()}\n\n$body',
        onSourceChanged: (_) {},
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      controller.appendTimestamp(DateTime(2026, 10, 5, 9, 38));
      final source = controller.document.toSource();
      expect(source, isNot(contains(r'\-')), reason: source);
      return source.substring(richSource.trimRight().length);
    }

    test('continues the journal list above the Reading log', () {
      expect(
        stamp('- 09:00 run\n\n== Reading\n- Read: A\n'),
        '\n\n- 09:00 run\n- 09:38 \n\n== Reading\n- Read: A\n',
      );
    });

    test('after a paragraph it starts a list, still before Reading', () {
      expect(
        stamp('Text para.\n\n== Reading\n- Read: A\n'),
        '\n\nText para.\n\n- 09:38 \n\n== Reading\n- Read: A\n',
      );
    });

    test('without a Reading log it is a list item at the end', () {
      expect(stamp('Text para.\n'), '\n\nText para.\n\n- 09:38 \n');
    });

    test('replaces a bare stamp before Reading', () {
      expect(
        stamp('- 09:00 run\n- 09:30\n\n== Reading\n- Read: A\n'),
        '\n\n- 09:00 run\n- 09:38 \n\n== Reading\n- Read: A\n',
      );
    });

    test('replaces a bare stamp at the end', () {
      expect(stamp('Text para.\n\n- 09:30\n'), '\n\nText para.\n\n- 09:38 \n');
    });

    test('does not replace a stamp with text', () {
      expect(
        stamp('- 09:00 run\n- 09:30 call\n\n== Reading\n- Read: A\n'),
        '\n\n- 09:00 run\n- 09:30 call\n- 09:38 \n\n== Reading\n- Read: A\n',
      );
    });

    test('replaces an empty bullet before Reading', () {
      expect(
        stamp('- 09:00 run\n-\n\n== Reading\n- Read: A\n'),
        '\n\n- 09:00 run\n- 09:38 \n\n== Reading\n- Read: A\n',
      );
    });
  });

  test(
    'rich document hides generated title and preserves unchanged source',
    () {
      final document = AnthorumDocument.parse(richSource);

      expect(document.visibleText, startsWith('привет, как дела?'));
      expect(document.visibleText, isNot(contains('= 2026-07-07')));
      expect(document.visibleText, contains('\uFFFC'));
      expect(document.toSource(), richSource);
    },
  );

  test('controller applies live bold and supports undo and redo', () {
    final saved = <String>[];
    final errors = <Object>[];
    final controller = AnthorumEditingController(
      source: richSource,
      onSourceChanged: saved.add,
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    const word = 'привет';
    controller.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: word.length,
    );

    controller.toggleBold();
    expect(saved.last, contains('#strong[привет]'));
    expect(errors, isEmpty);

    controller.undo();
    expect(saved.last, richSource);
    controller.redo();
    expect(saved.last, contains('#strong[привет]'));
  });

  test(
    'IME composition renders immediately and commits once with one undo',
    () {
      final saved = <String>[];
      final controller = AnthorumEditingController(
        source: richSource,
        onSourceChanged: saved.add,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      final old = controller.text;

      controller.value = TextEditingValue(
        text: old.replaceRange(0, 6, 'здрав'),
        selection: const TextSelection.collapsed(offset: 5),
        composing: const TextRange(start: 0, end: 5),
      );
      expect(controller.text, startsWith('здрав'));
      expect(saved, isEmpty);

      controller.value = TextEditingValue(
        text: old.replaceRange(0, 6, 'здравствуй'),
        selection: const TextSelection.collapsed(offset: 10),
        composing: const TextRange(start: 0, end: 10),
      );

      expect(controller.text, startsWith('здравствуй'));
      expect(controller.value.composing, const TextRange(start: 0, end: 10));
      expect(saved, isEmpty);

      controller.value = controller.value.copyWith(
        selection: const TextSelection.collapsed(offset: 10),
        composing: TextRange.empty,
      );

      expect(saved, hasLength(1));
      expect(saved.single, contains('здравствуй, как дела?'));
      expect(controller.selection, const TextSelection.collapsed(offset: 10));
      controller.undo();
      expect(controller.text, old);
    },
  );

  testWidgets('a word left open by the keyboard is handed over once', (
    tester,
  ) async {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'Buy ',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.value = const TextEditingValue(
      text: 'Buy milk',
      selection: TextSelection.collapsed(offset: 8),
      composing: TextRange(start: 4, end: 8),
    );
    await tester.pump(const Duration(milliseconds: 900));
    expect(saved, isEmpty);
    await tester.pump(const Duration(milliseconds: 200));
    expect(saved, ['Buy milk']);
    expect(controller.value.composing, const TextRange(start: 4, end: 8));
    // The keyboard goes on with the word, and Undo takes it back whole.
    controller.value = const TextEditingValue(
      text: 'Buy milkshake',
      selection: TextSelection.collapsed(offset: 13),
    );
    expect(saved.last, 'Buy milkshake');
    controller.undo();
    expect(controller.text, 'Buy ');
    await tester.pump(const Duration(seconds: 2));
  });

  test('Gboard suggestion replacement does not leave ghost characters', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'список ',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    controller.value = const TextEditingValue(
      text: 'список м',
      selection: TextSelection.collapsed(offset: 8),
      composing: TextRange(start: 7, end: 8),
    );
    controller.value = const TextEditingValue(
      text: 'список мир',
      selection: TextSelection.collapsed(offset: 10),
      composing: TextRange(start: 7, end: 10),
    );
    controller.value = const TextEditingValue(
      text: 'список мира',
      selection: TextSelection.collapsed(offset: 11),
    );

    expect(controller.text, 'список мира');
    expect(saved, ['список мира']);
    controller.undo();
    expect(controller.text, 'список ');
  });

  test('rapid trailing Enters are visible and serialize immediately', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'строка',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    controller.value = const TextEditingValue(
      text: 'строка\n',
      selection: TextSelection.collapsed(offset: 7),
    );
    expect(controller.text, 'строка\n');
    expect(saved.single, 'строка\n');

    controller.value = const TextEditingValue(
      text: 'строка\n\n',
      selection: TextSelection.collapsed(offset: 8),
    );
    expect(controller.text, 'строка\n\n');
    expect(saved.last, 'строка\n\n');

    controller.value = const TextEditingValue(
      text: 'строка\n\nм',
      selection: TextSelection.collapsed(offset: 9),
      composing: TextRange(start: 8, end: 9),
    );
    expect(controller.text, 'строка\n\nм');
    controller.value = controller.value.copyWith(composing: TextRange.empty);
    expect(saved.last, 'строка\n\nм');
  });

  test('heading formats only the current physical line and exits on Enter', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'first\nsecond\nthird',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.selection = const TextSelection.collapsed(offset: 8);

    controller.setHeading();

    expect(controller.text, 'first\n\nsecond\n\nthird');
    expect(saved.last, 'first\n\n= second\n\nthird');
    expect(controller.selection.baseOffset, 9);

    controller.selection = const TextSelection.collapsed(offset: 13);
    controller.value = const TextEditingValue(
      text: 'first\n\nsecond\n\n\nthird',
      selection: TextSelection.collapsed(offset: 14),
    );
    expect(controller.text, 'first\n\nsecond\n\n\n\nthird');
    expect(controller.document.blocks[2].style, AnthorumBlockStyle.paragraph);
  });

  test('programmatic actions finish composition and accept more IME text', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'a',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.value = const TextEditingValue(
      text: 'ab',
      selection: TextSelection.collapsed(offset: 2),
      composing: TextRange(start: 1, end: 2),
    );

    controller.setHeading();
    expect(controller.value.composing, TextRange.empty);
    expect(saved.last, '= ab');

    controller.value = const TextEditingValue(
      text: 'abc',
      selection: TextSelection.collapsed(offset: 3),
      composing: TextRange(start: 2, end: 3),
    );
    controller.value = controller.value.copyWith(composing: TextRange.empty);
    expect(saved.last, '= abc');
  });

  test('copy and paste inside TyLog retains rich formatting', () async {
    TestWidgetsFlutterBinding.ensureInitialized(); // for the clipboard
    String? saved;
    final controller = AnthorumEditingController(
      source: richSource,
      onSourceChanged: (value) => saved = value,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    final bold = controller.text.indexOf('Bold');
    controller.selection = TextSelection(
      baseOffset: bold,
      extentOffset: bold + 4,
    );
    await controller.copySelection();
    final target = controller.text.indexOf('italic') + 'italic'.length;
    controller.selection = TextSelection.collapsed(offset: target);

    await controller.paste();

    expect(saved, contains('#emph[italic]#strong[Bold]'));
  });

  test('a rich paste over two paragraphs replaces both', () async {
    TestWidgetsFlutterBinding.ensureInitialized(); // for the clipboard
    var saved = '';
    final controller = AnthorumEditingController(
      source: 'One word\n\nTwo\n\nThree',
      onSourceChanged: (value) => saved = value,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.selection = const TextSelection(baseOffset: 4, extentOffset: 8);
    await controller.copySelection();
    controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: controller.text.indexOf('Two') + 3,
    );
    await controller.paste();
    expect(saved.trim(), 'word\n\nThree');
  });

  group('a copied link stays a link', () {
    const link = '#link("https://example.org")[Shop]';
    const table = '#table(columns: 1, [a])';

    Future<(String, String)> pasted(
      String rest,
      TextSelection Function(String text) at,
    ) async {
      TestWidgetsFlutterBinding.ensureInitialized(); // for the clipboard
      var saved = '';
      final controller = AnthorumEditingController(
        source: '$link\n\n$rest',
        onSourceChanged: (value) => saved = value,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 1,
      );
      await controller.copySelection();
      controller.selection = at(controller.text);
      await controller.paste();
      final now = controller.text;
      controller.undo();
      expect(controller.document.toSource().trim(), '$link\n\n$rest'.trim());
      return (saved, now);
    }

    test('right before and after a table, and on the empty line', () async {
      for (final offset in [-1, 0, 1]) {
        final (_, text) = await pasted(
          'One\n\n$table\n\nTwo',
          (text) => TextSelection.collapsed(
            offset: text.lastIndexOf('\uFFFC') + offset,
          ),
        );
        expect('\uFFFC'.allMatches(text), hasLength(3), reason: '$offset');
        expect(text, isNot(contains('Shop')), reason: '$offset');
      }
    });

    test('over two paragraphs', () async {
      final (_, text) = await pasted(
        'One word\n\nTwo words\n\nThree',
        (text) => TextSelection(
          baseOffset: text.indexOf('word'),
          extentOffset: text.indexOf('words'),
        ),
      );
      expect(text, '\uFFFC\n\nOne \uFFFCwords\n\nThree');
    });

    test('never takes a table away with the selection', () async {
      final (_, text) = await pasted(
        'One\n\n$table\n\nTwo',
        (text) => TextSelection(
          baseOffset: text.indexOf('One'),
          extentOffset: text.length,
        ),
      );
      expect(text, contains('\n\uFFFC\n'));
    });
  });
}
