import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:anthorum_core/anthorum_core.dart' show boardColumnLabel;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';

import '../support/read_link.dart';
import '../support/temp_dir.dart';

final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

const _source = '''#import "/_system/tylog.typ" as tylog
#show: tylog.note.with(
  id: "2026-07-07",
  title: "2026-07-07",
  kind: "daily",
  date: "2026-07-07",
  tags: ("journal",),
)

= 2026-07-07

привет, как дела?

#strong[Bold] and #emph[italic]

#custom()[Keep exactly]
''';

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
  test('formatting examples in raw text and comments remain editable', () {
    const source =
        '= Day\n\n```typ\n\n#strong[example\n```\n\n'
        '// #emph[example\n\nText';
    final errors = <Object>[];
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: saved.add,
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    final at = controller.text.indexOf('Text') + 4;
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(at, at, '!'),
      selection: TextSelection.collapsed(offset: at + 1),
    );
    expect(errors, isEmpty);
    expect(saved.single, contains('Text!'));
  });
  test('unclosed table reports its original line and blocks writes', () {
    const source =
        '#import "/_system/tylog.typ" as tylog\n\n'
        '= Day\n\n#table(\n  columns: 2,\n  [one], [two]';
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
    expect(errors.single.toString(), 'Syntax error at line 5');
  });
  test('a link inserted inside a task string reports its source line', () {
    const source =
        '= Day\n\n#tylog.task(\n  id: "1",\n'
        '  text: "Ask #tylog.ref-note("angela")[Angela] tomorrow",\n'
        '  status: "todo",\n)\n\nOther text';
    final errors = <Object>[];
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: saved.add,
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    final at = controller.text.indexOf('Other text') + 5;
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(at, at, '!'),
      selection: TextSelection.collapsed(offset: at + 1),
    );
    expect(saved, isEmpty);
    expect(errors.single.toString(), contains('Syntax error at line 5'));
  });
  test('unclosed task on initial load reports its original source line', () {
    const source =
        '#import "/_system/tylog.typ" as tylog\n\n'
        '= Day\n\n#tylog.task(\n  id: "1",\n  text: "Call"';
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
    expect(errors.single.toString(), 'Syntax error at line 5');
  });
  test('doing task with blank lines remains editable and round-trips', () {
    const source =
        '#tylog.task(id: "t1", text: "First", status: "todo")\n\n'
        '#tylog.task(\n id: "t2",\n\n text: "Second", status: "doing"\n)';
    final document = AnthorumDocument.parse(source);
    expect(document.visibleText, contains('Second'));
    expect(document.toSource(), source);
    document.replace(
      document.visibleText.indexOf('First'),
      document.visibleText.indexOf('First') + 5,
      'Edited',
    );
    expect(document.toSource(), source.replaceFirst('First', 'Edited'));
  });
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
  test('rich paste across a task boundary preserves the task', () async {
    const task =
        '#tylog.task(id: "t", text: "Keep task", properties: (owner: "Ada",))';
    final errors = <Object>[];
    final controller = AnthorumEditingController(
      source: '*Bold* before\n\n$task\n\nafter',
      onSourceChanged: (_) {},
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 4);
    await controller.copySelection();
    controller.selection = TextSelection(
      baseOffset: controller.text.indexOf('before'),
      extentOffset: controller.text.indexOf('after') + 2,
    );
    await controller.paste();
    expect(errors, isEmpty);
    expect(controller.document.toSource(), contains(task));
    expect(controller.text, contains('Keep task'));
    expect(controller.text, endsWith('after'));
    expect(controller.document.toSource(), contains('#strong[Bold]'));
  });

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

  test('custom Typst after the standard import still shows a chip', () {
    const source =
        '#import "/_system/tylog.typ" as tylog\n\n'
        '#let custom = 1\n\nDaily text';
    final document = AnthorumDocument.parse(source);
    expect(document.blocks.first.protectedLabel, 'Special block (code)');
    expect(document.visibleText, contains('\uFFFC'));
    expect(document.toSource(), source);
  });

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
    expect(kMagicActionGroups['Insert'], contains(MagicAction.time));
    for (final alias in ['time', 'now', 'current time']) {
      expect(magicActionMatches(MagicAction.time, alias), isTrue);
    }
    for (final alias in ['image', 'photo', 'picture']) {
      expect(magicActionMatches(MagicAction.attachment, alias), isTrue);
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
        source: '${_source.trimRight()}\n\n$body',
        onSourceChanged: (_) {},
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      controller.appendTimestamp(DateTime(2026, 10, 5, 9, 38));
      final source = controller.document.toSource();
      expect(source, isNot(contains(r'\-')), reason: source);
      return source.substring(_source.trimRight().length);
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
      final document = AnthorumDocument.parse(_source);

      expect(document.visibleText, startsWith('привет, как дела?'));
      expect(document.visibleText, isNot(contains('= 2026-07-07')));
      expect(document.visibleText, contains('\uFFFC'));
      expect(document.toSource(), _source);
    },
  );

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
    final document = AnthorumDocument.parse(_source);
    final end = document.visibleText.indexOf('?') + 1;

    document.replace(end, end, ' Хорошо.');
    final saved = document.toSource();

    expect(saved, contains('привет, как дела? Хорошо.'));
    expect(saved, contains('#custom()[Keep exactly]'));
    expect(AnthorumDocument.parse(saved).visibleText, document.visibleText);
  });

  test('typing before a chip that sits right under another block opens its '
      'own paragraph (W45.34)', () {
    // `#table(` is cut out of `#block[` with a single newline above it; the
    // typed paragraph kept that newline and re-parsed into the block above,
    // so the keystroke was undone.
    final dir = Directory('.dart_tool/chip_edge_test')
      ..createSync(recursive: true);
    addTearDown(() => dir.deleteSync(recursive: true));
    for (final enter in [false, true]) {
      final saved = <String>[];
      final errors = <Object>[];
      final controller = AnthorumEditingController(
        source: '#block[\n#set text(size: 10pt)\n#table(columns: 1, [a])\n]',
        onSourceChanged: saved.add,
        onError: errors.add,
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      final text = controller.text;
      final at = text.indexOf('\u{FFFC}', 1);
      controller.selection = TextSelection.collapsed(offset: at);
      controller.value = TextEditingValue(
        text: text.replaceRange(at, at, enter ? '\n' : 'x'),
        selection: TextSelection.collapsed(offset: at + 1),
      );
      expect(errors, isEmpty, reason: 'enter=$enter');
      expect(
        saved.last,
        contains(enter ? '10pt)\n\n\n\n#table' : '10pt)\n\nx\n\n#table'),
        reason: 'enter=$enter',
      );
      final file = File('${dir.path}/out$enter.typ')
        ..writeAsStringSync(saved.last);
      final result = Process.runSync('typst', [
        'compile',
        file.path,
        '${file.path}.pdf',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }
  });

  test('controller applies live bold and supports undo and redo', () {
    final saved = <String>[];
    final errors = <Object>[];
    final controller = AnthorumEditingController(
      source: _source,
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
    expect(saved.last, _source);
    controller.redo();
    expect(saved.last, contains('#strong[привет]'));
  });

  test('constructor redirect still parses the source exactly once effectively '
      '(document and displayed text agree)', () {
    final controller = AnthorumEditingController(
      source: _source,
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    final expected = AnthorumDocument.parse(_source).visibleText;
    expect(controller.text, expected);
    expect(controller.document.visibleText, expected);
    expect(controller.document.visibleText, controller.text);
    expect(shouldUseVirtualPlainEditor(controller), isFalse);
  });

  test('heading, list, and task actions work on an empty document', () {
    AnthorumEditingController controller(List<String> saved) =>
        AnthorumEditingController(
          source: '',
          onSourceChanged: saved.add,
          onError: (error) => fail('$error'),
          onProtectedTap: (_) {},
        );

    final headingSaved = <String>[];
    final heading = controller(headingSaved);
    addTearDown(heading.dispose);
    heading.setHeading();
    expect(headingSaved.last, startsWith('='));

    final listSaved = <String>[];
    final list = controller(listSaved);
    addTearDown(list.dispose);
    list.setBulletList();
    expect(listSaved.last, startsWith('-'));

    final taskSaved = <String>[];
    final task = controller(taskSaved);
    addTearDown(task.dispose);
    task.applyMagic(
      const MagicRequest(
        action: MagicAction.task,
        id: 'task-1',
        value: 'Write report',
      ),
    );
    expect(taskSaved.last, contains('#tylog.task('));
    expect(taskSaved.last, contains('text: "Write report"'));
  });

  test(
    'IME composition renders immediately and commits once with one undo',
    () {
      final saved = <String>[];
      final controller = AnthorumEditingController(
        source: _source,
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

  test('a bare email parses as a mailto link atom and round-trips', () {
    final document = AnthorumDocument.parse('Email: ana.lopes@example.org now');
    final atoms = document.blocks
        .expand((block) => block.parts)
        .where((part) => part.isAtom)
        .toList();
    expect(atoms.length, 1);
    expect(
      atoms.single.source,
      '#link("mailto:ana.lopes@example.org")[ana.lopes\\@example.org]',
    );
    expect(atoms.single.label, 'ana.lopes@example.org');
    // Untouched, the bare source is preserved verbatim (no bulk rewrite)...
    expect(document.toSource(), 'Email: ana.lopes@example.org now');
    expect(
      AnthorumDocument.parse(document.toSource()).visibleText,
      document.visibleText,
    );
  });

  test('editing an email note migrates the bare address to #link on save', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'Reach me: a@b.com',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    // Append a character to the paragraph so the block becomes dirty.
    controller.value = TextEditingValue(
      text: '${controller.text}!',
      selection: TextSelection.collapsed(offset: controller.text.length + 1),
    );
    expect(saved.last, contains('#link("mailto:a@b.com")[a\\@b.com]'));
  });

  test(
    'a full stop or colon after @key is text; a figure shows its caption',
    () {
      final labels = [
        for (final source in [
          'as in @fisher1936.',
          'from Shannon @shannon1948:',
          '#figure(box(f.at("petal length")), caption: [Petals, in cm])',
          '#figure(box(f.at("petal length")))',
        ])
          AnthorumDocument.parse(source).blocks
              .expand((block) => block.parts)
              .where((part) => part.isAtom)
              .single
              .label,
      ];
      expect(labels, [
        'fisher1936',
        'shannon1948',
        'Figure: Petals, in cm',
        'Figure',
      ]);
    },
  );

  test('a citation @key stays a citation; an email @domain does not', () {
    final document = AnthorumDocument.parse(
      'write user@host.com see @knuth1984',
    );
    final sources = document.blocks
        .expand((block) => block.parts)
        .where((part) => part.isAtom)
        .map((part) => part.source)
        .toList();
    expect(sources, [
      '#link("mailto:user@host.com")[user\\@host.com]',
      '@knuth1984',
    ]);
  });

  test('typing an email then space converts it to a mailto link chip', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'Contact ',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.selection = const TextSelection.collapsed(offset: 8);
    for (final ch in 'me@x.com '.split('')) {
      final at = controller.selection.baseOffset;
      controller.value = TextEditingValue(
        text: controller.text.replaceRange(at, at, ch),
        selection: TextSelection.collapsed(offset: at + 1),
      );
    }
    expect(saved.last, 'Contact #link("mailto:me@x.com")[me\\@x.com] ');
    expect(
      controller.document.blocks
          .expand((block) => block.parts)
          .where((part) => part.isAtom)
          .length,
      1,
    );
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

  testWidgets('an #image atom renders as a real picture when bytes resolve', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source: 'See #image("/assets/x.png") end',
            imageResolver: (path) async =>
                path == '/assets/x.png' ? _tinyPng : null,
          ),
        ),
      ),
    );
    await tester.pump(); // resolve the bytes future
    await tester.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(find.textContaining('/assets/x.png'), findsNothing);
  });

  testWidgets('an #image atom falls back to a chip when bytes are missing', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source: 'See #image("/assets/x.png") end',
            imageResolver: (path) async => null,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(Image), findsNothing);
    expect(find.textContaining('/assets/x.png'), findsOneWidget);
  });

  testWidgets('inline chips show a type-specific icon', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source:
                'a #link("mailto:me@x.com")[me\\@x.com] '
                'b #link("https://x.com")[site] '
                'c #tylog.ref-note("p")[Ann] '
                'd #tylog.ref-note("q")[Rome] '
                'e #tylog.tag("topic")',
            resolveKind: (id) => const {'p': 'person', 'q': 'place'}[id],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byIcon(Icons.alternate_email), findsOneWidget); // email
    expect(find.byIcon(AppIcons.link), findsOneWidget); // http link
    expect(find.byIcon(Icons.person_outline), findsOneWidget); // person
    expect(find.byIcon(Icons.location_on_outlined), findsOneWidget); // place
    expect(find.byIcon(Icons.tag), findsOneWidget); // tag
  });

  testWidgets(
    'event chip resolves after indexing and has readable wrapped lines',
    (tester) async {
      var indexed = false;
      const title =
          'A long calendar class title repeated over several wrapped lines with plenty of words';
      final controller = AnthorumEditingController(
        source: '',
        onSourceChanged: (_) {},
        onError: (e) => fail('$e'),
        onProtectedTap: (_) {},
        resolveKind: (_) => indexed ? 'event' : 'unresolved',
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnthorumRichEditor(
              controller: controller,
              onInsert: () async {},
              onMentionQuery: (_, _) async => const [
                MentionSuggestion(id: 'class', title: title, noteKind: 'event'),
              ],
              onSelectMention: (_) async {
                indexed = true;
              },
            ),
          ),
        ),
      );
      final field = find.byKey(const Key('rich-journal-editor'));
      await tester.tap(field);
      await tester.enterText(field, '[[Class');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(indexed, isTrue);
      // The editor toolbar has its own add button; the chip must have none.
      expect(find.byIcon(Icons.add_circle_outline), findsOneWidget);
      expect(find.byIcon(Icons.description_outlined), findsOneWidget);
      final label = tester.widget<Text>(find.text(title));
      expect(label.style?.height, greaterThanOrEqualTo(1.5));
      expect(
        tester.getSize(find.text(title)).height,
        greaterThan(label.style!.fontSize! * 2),
      );
    },
  );

  testWidgets('unresolved note chips show create styling', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source:
                '#tylog.ref-note("ghost")[Ghost] '
                '#tylog.ref-note("real")[Real]',
            resolveKind: (target) => target == 'ghost' ? 'unresolved' : 'note',
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.add_circle_outline), findsOneWidget);
    expect(find.byIcon(Icons.description_outlined), findsOneWidget);
    final ghost = readLinkSpan(tester, 'Ghost');
    expect(ghost.style?.decoration, TextDecoration.underline);
    expect(ghost.style?.decorationStyle, TextDecorationStyle.dashed);
  });

  testWidgets('read view forwards tapped atom source', (tester) async {
    String? tapped;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source: '#tylog.ref-note("p")[Ann]',
            onAtomTap: (source) => tapped = source,
          ),
        ),
      ),
    );

    await tapReadLink(tester, 'Ann');

    expect(tapped, startsWith('#tylog.ref-note("p")'));
  });

  testWidgets('read view atoms are inert without a tap callback', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(source: '#tylog.ref-note("p")[Ann]'),
        ),
      ),
    );

    expect(readLinkSpan(tester, 'Ann').recognizer, isNull);
    await tapReadLink(tester, 'Ann');
    await tester.pump();
  });

  testWidgets('a long note link stays on the time line and wraps in place', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const title = 'Automatic work logging for TyLog agents';
    final controller = AnthorumEditingController(
      source: '- 01:44 #tylog.ref-note("log")[$title]',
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
    final label = find.text(title);
    final editable = tester
        .state<EditableTextState>(find.byType(EditableText).first)
        .renderEditable;
    final at = controller.text.indexOf('01:44');
    final timeTop = editable
        .getBoxesForSelection(
          TextSelection(baseOffset: at, extentOffset: at + 5),
        )
        .first
        .toRect()
        .shift(editable.localToGlobal(Offset.zero))
        .top;
    final labelRect = tester.getRect(label);
    // Same line as the time (not dropped below it), wrapped to two lines.
    expect(labelRect.top, lessThan(timeTop + 8));
    expect(labelRect.height, greaterThan(40));
    expect(labelRect.right, lessThanOrEqualTo(400));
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

  testWidgets('a long read-mode link wraps after the time like text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const title = 'Automatic work logging for TyLog agents and more words';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source: '- 01:44 #tylog.ref-note("log")[$title]',
          ),
        ),
      ),
    );
    await tester.pump();
    final paragraph = readParagraphWith(tester, title);
    final plain = paragraph.text.toPlainText();
    final timeBox = paragraph
        .getBoxesForSelection(
          TextSelection(
            baseOffset: plain.indexOf('01:44'),
            extentOffset: plain.indexOf('01:44') + 5,
          ),
        )
        .first;
    final start = plain.indexOf(title);
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: start, extentOffset: start + title.length),
    );
    // Starts on the time's line and continues on the next, like words.
    expect(boxes.first.top, moreOrLessEquals(timeBox.top, epsilon: 4));
    expect(boxes.last.top, greaterThan(boxes.first.top));
  });

  testWidgets('atom labels drop importer markup escapes', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source: r'a #link("https://x.com")[GitHub\-репозиторий] b',
          ),
        ),
      ),
    );
    await tester.pump();
    readLinkSpan(tester, 'GitHub-репозиторий');
    expect(find.textContaining(r'\-', findRichText: true), findsNothing);
  });

  testWidgets('inline chips never overlap the surrounding text lines', (
    tester,
  ) async {
    for (final scale in [1.0, 1.3]) {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: AnthorumReadView(
              source:
                  'aaa bbb #link("https://x.com")[link label] ccc ddd\n\n'
                  'next paragraph line',
            ),
          ),
        ),
      );
      await tester.pump();
      final chipRect = readLinkRect(tester, 'link label');
      final paragraph = tester.renderObject<RenderParagraph>(
        find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText().contains('next'),
        ),
      );
      final plain = paragraph.text.toPlainText();
      final start = plain.indexOf('next paragraph line');
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(
          baseOffset: start,
          extentOffset: start + 'next paragraph line'.length,
        ),
      );
      expect(boxes, isNotEmpty);
      for (final box in boxes) {
        final global = box.toRect().shift(paragraph.localToGlobal(Offset.zero));
        expect(
          chipRect.overlaps(global.deflate(0.5)),
          isFalse,
          reason: 'chip $chipRect overlaps text $global at scale $scale',
        );
      }
    }
  });

  testWidgets('inline images never overlap the following text in the editor', (
    tester,
  ) async {
    // A 10x300 image: tall enough that a strut-forced line box (~25px)
    // cannot contain it — the regression this test guards against.
    final tallPng = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
        const Rect.fromLTWH(0, 0, 10, 300),
        Paint()..color = const Color(0xFF336699),
      );
      final image = await recorder.endRecording().toImage(10, 300);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    });
    final controller = AnthorumEditingController(
      source: 'intro line\n\n#image("/assets/tall.png")\n\nnext paragraph line',
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
      imageResolver: (path) async => tallPng,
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
    await tester.pump(); // bytes future resolves → Image mounts
    await tester.runAsync(
      () => precacheImage(
        MemoryImage(tallPng!),
        tester.element(find.byType(AnthorumRichEditor)),
      ),
    );
    await tester.pump(); // decoded image relayouts to full height
    await tester.pump();

    final imageRect = tester.getRect(find.byType(Image));
    expect(
      imageRect.height,
      greaterThan(100),
      reason: 'image must be decoded at full size for the check to bite',
    );
    final editable = tester.allRenderObjects.whereType<RenderEditable>().single;
    final start = controller.text.indexOf('next paragraph line');
    expect(start, greaterThan(0));
    final boxes = editable.getBoxesForSelection(
      TextSelection(
        baseOffset: start,
        extentOffset: start + 'next paragraph line'.length,
      ),
    );
    expect(boxes, isNotEmpty);
    for (final box in boxes) {
      final global = box.toRect().shift(editable.localToGlobal(Offset.zero));
      expect(
        imageRect.overlaps(global.deflate(0.5)),
        isFalse,
        reason: 'image $imageRect overlaps text $global',
      );
    }
  });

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

  test('task magic places the caret at the end of the task text', () {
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

    controller.applyMagic(
      const MagicRequest(
        action: MagicAction.task,
        id: 'task-1',
        value: 'Write report',
      ),
    );
    final caret =
        controller.text.indexOf('Write report') + 'Write report'.length;
    // The task renders as an editable checklist line now, so the caret sits
    // right after its text — not at the very end of the document (there is
    // still a trailing empty paragraph after it).
    expect(controller.selection.baseOffset, caret);
    expect(controller.text, contains('☐ Write report'));
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(caret, caret, 'x'),
      selection: TextSelection.collapsed(offset: caret + 1),
      composing: TextRange(start: caret, end: caret + 1),
    );
    controller.value = controller.value.copyWith(composing: TextRange.empty);

    expect(saved.last, startsWith('seed\n\n#tylog.task('));
    expect(saved.last, contains('text: "Write reportx"'));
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

  test('collapsed Bold styles subsequently typed text', () {
    String? saved;
    final controller = AnthorumEditingController(
      source: _source,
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

  test('Typst shorthand and lists render richly and serialize safely', () {
    final document = AnthorumDocument.parse(
      '*bold* and _italic_\n\n- one\n- two',
    );
    expect(document.visibleText, 'bold and italic\n\n• one\n• two');

    final one = document.visibleText.indexOf('one');
    document.replace(one, one + 3, 'ONE');

    expect(document.toSource(), '*bold* and _italic_\n\n- ONE\n- two');
  });

  test('deleting a protected card removes the complete source node', () {
    final controller = AnthorumEditingController(
      source: _source,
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
    final document = AnthorumDocument.parse(_source);
    final block = document.blocks.first;
    block
      ..parts.add(
        AnthorumInline.atom(source: '#broken[', label: 'Broken', id: 'broken'),
      )
      ..dirty = true;

    expect(document.toSource, throwsFormatException);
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

  const markdownTable =
      '| По-португальски  | Произношение     | Перевод           |\n'
      '| ---------------- | ---------------- | ----------------- |\n'
      '| Estou bem, e tu? | Штоу бэйм, и ту? | Хорошо, а ты?     |\n'
      '| Tudo fixe!       | Туду фиш!        | Всё [отлично]!    |\n';
  const typstTable =
      '#table(\n'
      '  columns: 3,\n'
      '  [*По-португальски*], [*Произношение*], [*Перевод*],\n'
      '  [Estou bem, e tu?], [Штоу бэйм, и ту?], [Хорошо, а ты?],\n'
      '  [Tudo fixe!], [Туду фиш!], [Всё \\[отлично\\]!],\n'
      ')';

  test('a Markdown table converts to a Typst table', () {
    expect(markdownTableSource(markdownTable), typstTable);
    expect(
      markdownTableSource(
        '| Sepal Length| Sepal Width| Petal Length| Petal Width|      Species |\n'
        '\n'
        '|-----------------:|----------------:|-----------------:|---------------:|:---------------|\n'
        '\n'
        '|                 5.1|                3.3|                  1.7|              0.5|        setosa |\n'
        '\n'
        '|                4.8|                3.0|                  1.4|              0.1|        setosa |',
      ),
      '#table(\n'
      '  columns: 5,\n'
      '  [*Sepal Length*], [*Sepal Width*], [*Petal Length*], [*Petal Width*], [*Species*],\n'
      '  [5.1], [3.3], [1.7], [0.5], [setosa],\n'
      '  [4.8], [3.0], [1.4], [0.1], [setosa],\n'
      ')',
    );
    expect(
      markdownTableSource('a | b\n:--- | ---:\n1\n'),
      '#table(\n  columns: 2,\n  [*a*], [*b*],\n  [1], [],\n)',
    );
    expect(markdownTableSource('| a | b |\n| x | y |'), isNull); // no rule
    expect(markdownTableSource('- one\n- two'), isNull);
    expect(markdownTableSource('| only |\n| --- |'), isNull); // one column
  });

  testWidgets('a pasted Markdown table becomes a table', (tester) async {
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? <String, dynamic>{'text': markdownTable}
          : null,
    );
    var saved = '';
    final controller = AnthorumEditingController(
      source: 'note',
      onSourceChanged: (value) => saved = value,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.selection = TextSelection.collapsed(
      offset: controller.text.length,
    );
    await controller.paste();
    expect(saved, contains(typstTable));
    expect(AnthorumDocument.parse(saved).toSource(), saved);
  });

  test('a selected Markdown table converts to a table', () {
    var saved = '';
    final controller = AnthorumEditingController(
      source: 'Before\n\n${markdownTable.trim()}\n\nAfter',
      onSourceChanged: (value) => saved = value,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    final start = controller.text.indexOf('| По');
    final end = controller.text.indexOf('After');
    controller.selection = TextSelection(
      baseOffset: start,
      extentOffset: start + 3,
    );
    expect(controller.selectedTableSource, isNull); // a fragment is not a table
    controller.selection = TextSelection(baseOffset: start, extentOffset: end);
    expect(controller.selectedTableSource, isNotNull);
    expect(controller.convertSelectionToTable(), isTrue);
    expect(saved, contains(typstTable));
    expect(saved, startsWith('Before'));
    expect(saved.trimRight(), endsWith('After'));
  });

  test('copy and paste inside TyLog retains rich formatting', () async {
    String? saved;
    final controller = AnthorumEditingController(
      source: _source,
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

  testWidgets('rich field renders protected source as a card', (tester) async {
    String? opened;
    final controller = AnthorumEditingController(
      source: _source,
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

  testWidgets('unknown inline call keeps surrounding prose editable', (
    tester,
  ) async {
    const source = 'Before #footnote[note text] after and #link("https://x")\n';
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    expect(controller.text, contains('Before ￼ after and ￼'));
    expect(controller.document.toSource(), source);

    // Prose around the atoms stays editable.
    final after = controller.text.indexOf('after');
    controller.document.replace(after, after + 5, 'AFTER');
    expect(controller.document.toSource(), contains('AFTER and'));
    expect(controller.document.toSource(), contains('#footnote[note text]'));
    expect(controller.document.toSource(), contains('#link("https://x")'));
  });

  testWidgets('format toolbar tap keeps focus and applies bold', (
    tester,
  ) async {
    String? saved;
    final controller = AnthorumEditingController(
      source: _source,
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

  test(
    'a full-fat task renders as an editable checklist line, byte-identical',
    () {
      const todoSource =
          '#tylog.task(\n'
          '  id: "t1",\n'
          '  text: "Ship it",\n'
          '  due: "2026-07-20",\n'
          '  project: "Launch",\n'
          '  priority: "high",\n'
          '  recurrence: "weekly",\n'
          '  properties: (owner: "alex"),\n'
          ')';
      final controller = AnthorumEditingController(
        source: todoSource,
        onSourceChanged: (_) {},
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);

      expect(controller.text, '☐ Ship it');
      expect(controller.text, isNot(contains('￼')));
      expect(AnthorumDocument.parse(todoSource).toSource(), todoSource);

      const doneSource =
          '#tylog.task(\n'
          '  id: "t1",\n'
          '  text: "Ship it",\n'
          '  status: "done",\n'
          '  due: "2026-07-20",\n'
          '  project: "Launch",\n'
          '  priority: "high",\n'
          '  recurrence: "weekly",\n'
          '  properties: (owner: "alex"),\n'
          ')';
      expect(AnthorumDocument.parse(doneSource).visibleText, '☑ Ship it');
    },
  );

  test('typing at the end of a task line changes only the text field', () {
    const source =
        '#tylog.task(\n'
        '  id: "t1",\n'
        '  text: "Ship it",\n'
        '  due: "2026-07-20",\n'
        '  project: "Launch",\n'
        ')';
    String? saved;
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: (value) => saved = value,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    controller.value = TextEditingValue(
      text: '${controller.text} today',
      selection: TextSelection.collapsed(offset: controller.text.length + 6),
    );

    expect(
      saved,
      source.replaceFirst('text: "Ship it"', 'text: "Ship it today"'),
    );
  });

  test('Enter at the end of a task line opens a paragraph beneath it', () {
    const source =
        '#tylog.task(id: "t1", text: "Ship it", due: none, project: none)';
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    controller.selection = TextSelection.collapsed(
      offset: controller.text.length,
    );
    controller.value = TextEditingValue(
      text: '${controller.text}\n',
      selection: TextSelection.collapsed(offset: controller.text.length + 1),
    );

    expect(controller.text, '☐ Ship it\n\n');
    expect(controller.selection.baseOffset, controller.text.length);
    expect(saved.last, contains('#tylog.task('));

    controller.value = TextEditingValue(
      text: '${controller.text}note',
      selection: TextSelection.collapsed(offset: controller.text.length + 4),
    );
    expect(controller.text, '☐ Ship it\n\nnote');
    expect(saved.last, contains('#tylog.task('));
    expect(saved.last, endsWith('\n\nnote'));
  });

  test('backspace at task content start converts the line to a paragraph', () {
    const source =
        '#tylog.task(id: "t1", text: "Ship it", due: none, project: none)';
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    // Caret right after "☐ "; backspace removes the char at lineStart + 1
    // (the space), which is exactly what a real backspace there produces.
    controller.selection = const TextSelection.collapsed(offset: 2);
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(1, 2, ''),
      selection: const TextSelection.collapsed(offset: 1),
    );

    expect(controller.text, 'Ship it');
    expect(saved.last, isNot(contains('#tylog.task')));
  });

  test('Enter on an empty task line converts it to a paragraph', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    controller.applyMagic(
      const MagicRequest(action: MagicAction.task, id: 'task-1', value: ''),
    );
    // insertBlock always leaves a trailing empty paragraph after the task.
    expect(controller.text, '☐ \n\n');
    expect(controller.selection.baseOffset, 2);

    controller.value = TextEditingValue(
      text: controller.text.replaceRange(2, 2, '\n'),
      selection: const TextSelection.collapsed(offset: 3),
    );

    expect(saved.last, isNot(contains('#tylog.task')));
  });

  test('tapping the checkbox toggles status and preserves other fields', () {
    const source =
        '#tylog.task(\n'
        '  id: "t1",\n'
        '  text: "Ship it",\n'
        '  due: "2026-07-20",\n'
        '  project: "Launch",\n'
        ')';
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    controller.selection = const TextSelection.collapsed(offset: 0);
    controller.handleEditorTap();

    expect(controller.text, startsWith('☑'));
    expect(controller.selection.baseOffset, 2);
    expect(saved.last, contains('status: "done"'));
    expect(saved.last, contains('text: "Ship it"'));
    expect(saved.last, contains('due: "2026-07-20"'));
    expect(saved.last, contains('project: "Launch"'));

    controller.selection = const TextSelection.collapsed(offset: 0);
    controller.handleEditorTap();
    expect(controller.text, startsWith('☐'));
    expect(saved.last, contains('status: "todo"'));

    // Stale-source case: edit the text first, then toggle. Both the new
    // text and the new status must land in the saved source.
    controller.selection = TextSelection.collapsed(
      offset: controller.text.length,
    );
    controller.value = TextEditingValue(
      text: '${controller.text} today',
      selection: TextSelection.collapsed(offset: controller.text.length + 6),
    );
    expect(saved.last, contains('text: "Ship it today"'));
    // Status was explicitly written back to "todo" by the previous toggle;
    // a plain text edit must leave it untouched.
    expect(saved.last, contains('status: "todo"'));

    controller.selection = const TextSelection.collapsed(offset: 0);
    controller.handleEditorTap();
    expect(saved.last, contains('text: "Ship it today"'));
    expect(saved.last, contains('status: "done"'));
  });

  test('typing between the glyph and space is rejected', () {
    const source =
        '#tylog.task(id: "t1", text: "Ship it", due: none, project: none)';
    final errors = <Object>[];
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: (_) {},
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    final before = controller.text;

    controller.value = TextEditingValue(
      text: controller.text.replaceRange(1, 1, 'x'),
      selection: const TextSelection.collapsed(offset: 2),
    );

    expect(errors, isNotEmpty);
    expect(controller.text, before);
  });

  test('editing one task leaves a sibling task byte-identical', () {
    const source =
        'Intro\n\n'
        '#tylog.task(id: "t1", text: "First", due: none, project: none)\n\n'
        'Middle\n\n'
        '#tylog.task(id: "t2", text: "Second", due: none, project: none)\n';
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    final target = controller.text.lastIndexOf('Second') + 'Second'.length;
    controller.selection = TextSelection.collapsed(offset: target);
    controller.value = TextEditingValue(
      text: controller.text.replaceRange(target, target, '!'),
      selection: TextSelection.collapsed(offset: target + 1),
    );

    expect(saved.last, contains('#tylog.task(id: "t1", text: "First"'));
    expect(saved.last, contains('text: "Second!"'));
  });

  test(
    'quotes and backslashes in task text round-trip through save and load',
    () {
      const source =
          '#tylog.task(id: "t1", text: "Plain", due: none, project: none)';
      String? saved;
      final controller = AnthorumEditingController(
        source: source,
        onSourceChanged: (value) => saved = value,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);

      const newText = 'Say "hi" \\ ok';
      controller.value = TextEditingValue(
        text: '☐ $newText',
        selection: TextSelection.collapsed(offset: 2 + newText.length),
      );

      expect(saved, isNotNull);
      final reloaded = AnthorumEditingController(
        source: saved!,
        onSourceChanged: (_) {},
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(reloaded.dispose);
      expect(reloaded.text, '☐ $newText');
    },
  );

  test('a mention replaces the selected trigger text in one atomic edit', () {
    // The popup used to delete "[[query" via one controller assignment and
    // insert the reference via a second — a revert firing between the two
    // left the document mangled. With replaceSelection the whole swap is a
    // single applyMagic call: one edit, one validation, one undo step.
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'seed [[Ho\n',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    final start = controller.text.indexOf('[[Ho');
    expect(start, greaterThanOrEqualTo(0));
    controller.selection = TextSelection(
      baseOffset: start,
      extentOffset: start + '[[Ho'.length,
    );

    controller.applyMagic(
      const MagicRequest(
        action: MagicAction.noteLink,
        id: 'home-assistant',
        value: 'Home Assistant',
        replaceSelection: true,
      ),
    );

    // The reference renders as an atom placeholder in visible text; the
    // emitted source carries the actual call.
    expect(controller.text, isNot(contains('[[Ho')));
    expect(saved.last, contains('#tylog.ref-note("home-assistant")'));
    expect(saved.last, contains('Home Assistant'));
    expect(saved.last, isNot(contains('[[Ho')));
  });

  test('applyMagic(task) places the caret at the end of the task text', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: '',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    controller.applyMagic(
      const MagicRequest(
        action: MagicAction.task,
        id: 'task-1',
        value: 'Write report',
      ),
    );

    expect(controller.text, contains('☐ Write report'));
    final caret =
        controller.text.indexOf('Write report') + 'Write report'.length;
    expect(controller.selection.baseOffset, caret);

    controller.value = TextEditingValue(
      text: controller.text.replaceRange(caret, caret, '!'),
      selection: TextSelection.collapsed(offset: caret + 1),
    );
    expect(controller.text, contains('Write report!'));
    expect(saved.last, contains('#tylog.task('));
  });

  test('a structurally malformed task stays a protected chip', () {
    const source = '#tylog.task(id: someVar, text: myText)';
    final controller = AnthorumEditingController(
      source: source,
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    expect(controller.text, '￼');
    expect(AnthorumDocument.parse(source).toSource(), source);
  });

  const fullFatTaskAndNote =
      '#tylog.task(\n'
      '  id: "t1",\n'
      '  text: "Ship it",\n'
      '  due: "2026-07-20",\n'
      '  project: "Launch",\n'
      '  priority: "high",\n'
      '  recurrence: "weekly",\n'
      '  properties: (owner: "alex"),\n'
      ')\n\n'
      'Notes here';

  test('pasting text with a blank line into a task line is refused and the '
      'task is preserved', () {
    final errors = <Object>[];
    final controller = AnthorumEditingController(
      source: fullFatTaskAndNote,
      onSourceChanged: (_) {},
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    final before = controller.text;
    expect(before, '☐ Ship it\n\nNotes here');
    final caret = before.indexOf('Ship');

    controller.selection = TextSelection.collapsed(offset: caret);
    controller.value = TextEditingValue(
      text: before.replaceRange(caret, caret, 'X\n\nY'),
      selection: TextSelection.collapsed(offset: caret + 4),
    );

    expect(errors, isNotEmpty);
    expect(controller.text, before);
    // Task bytes, including recurrence/properties, survive intact.
    expect(controller.document.toSource(), fullFatTaskAndNote);
  });

  test('a selection spanning from mid-task-text into the next paragraph is '
      'refused', () {
    final errors = <Object>[];
    final controller = AnthorumEditingController(
      source: fullFatTaskAndNote,
      onSourceChanged: (_) {},
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    final before = controller.text;
    final start = before.indexOf('Ship');
    final end = before.indexOf('Notes') + 2;

    controller.selection = TextSelection(baseOffset: start, extentOffset: end);
    controller.value = TextEditingValue(
      text: before.replaceRange(start, end, 'Z'),
      selection: TextSelection.collapsed(offset: start + 1),
    );

    expect(errors, isNotEmpty);
    expect(controller.text, before);
    expect(controller.document.toSource(), fullFatTaskAndNote);
  });

  test('pasting a blank-line paste at the exact end of a task line is refused '
      'and the task is preserved', () {
    final errors = <Object>[];
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: fullFatTaskAndNote,
      onSourceChanged: saved.add,
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    final before = controller.text;
    // Caret exactly at the task line's trailing boundary (range.end),
    // the ordinary end-of-task caret position.
    final caret = before.indexOf('\n\n');
    expect(before.substring(0, caret), '☐ Ship it');

    controller.selection = TextSelection.collapsed(offset: caret);
    controller.value = TextEditingValue(
      text: before.replaceRange(caret, caret, 'Foo\n\nBar'),
      selection: TextSelection.collapsed(offset: caret + 8),
    );

    expect(errors, isNotEmpty);
    expect(controller.text, before);
    expect(controller.document.toSource(), fullFatTaskAndNote);
    if (saved.isNotEmpty) {
      expect(saved.last, contains('recurrence: "weekly"'));
      expect(saved.last, contains('properties: (owner: "alex")'));
      expect(saved.last, contains('#tylog.task('));
    }
  });

  test('deleting a whole task line (through into the next paragraph) is '
      'allowed and drops the task from the source', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: fullFatTaskAndNote,
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    final before = controller.text;
    // Covers the entire task line's range plus the first char of the
    // following paragraph ("N" of "Notes").
    const start = 0;
    final end = before.indexOf('Notes') + 1;

    controller.selection = TextSelection(baseOffset: start, extentOffset: end);
    controller.value = TextEditingValue(
      text: before.replaceRange(start, end, ''),
      selection: const TextSelection.collapsed(offset: start),
    );

    expect(saved, isNotEmpty);
    expect(saved.last, isNot(contains('#tylog.task(')));
  });

  testWidgets(
    'checkbox long press opens anchored status popup without selection',
    (tester) async {
      tester.view.physicalSize = const Size(405, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = AnthorumEditingController(
        source: 'Above\n\n#tylog.task(id: "t1", text: "Ship it")\n',
        onSourceChanged: (_) {},
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Column(
              children: [
                const SizedBox(key: Key('header'), height: 56),
                Expanded(
                  child: AnthorumRichEditor(
                    controller: controller,
                    onInsert: () async {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final editable = tester
          .state<EditableTextState>(find.byType(EditableText))
          .renderEditable;
      final glyph = editable.getLocalRectForCaret(
        TextPosition(offset: controller.text.indexOf('☐')),
      );
      final point = editable.localToGlobal(glyph.center);
      final before = controller.selection;
      await tester.longPressAt(point);
      await tester.pumpAndSettle();
      expect(controller.selection, before);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      final todo = tester.getRect(find.text(boardColumnLabel('todo')));
      final cancelled = tester.getRect(
        find.text(boardColumnLabel('cancelled')),
      );
      expect(cancelled.top, greaterThan(todo.bottom));
      expect(todo.top, greaterThan(point.dy));
      expect(
        todo.top,
        greaterThan(tester.getBottomLeft(find.byKey(const Key('header'))).dy),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(boardColumnLabel('todo')), findsNothing);
      expect(find.byType(AnthorumRichEditor), findsOneWidget);
      await tester.longPressAt(point);
      await tester.pumpAndSettle();
      await tester.tap(find.text(boardColumnLabel('doing')));
      await tester.pumpAndSettle();
      expect(controller.document.toSource(), contains('status: "doing"'));
      expect(controller.selection.isCollapsed, isTrue);
      expect(find.text(boardColumnLabel('todo')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('tapping the task checkbox glyph toggles its status', (
    tester,
  ) async {
    const source =
        '#tylog.task(id: "t1", text: "Ship it", due: none, project: none)\n';
    String? saved;
    final controller = AnthorumEditingController(
      source: source,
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
    // Let the caret reveal settle and the double-tap window pass: the glyph
    // tap below must be a new tap on a resting field.
    await tester.pumpAndSettle();
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));

    final editableState = tester.state<EditableTextState>(
      find.byType(EditableText),
    );
    final renderEditable = editableState.renderEditable;
    final caretRect = renderEditable.getLocalRectForCaret(
      const TextPosition(offset: 0),
    );
    await tester.tapAt(renderEditable.localToGlobal(caretRect.center));
    await tester.pump();

    expect(saved, contains('status: "done"'));
  });

  testWidgets(
    'typing @Fer and tapping a suggestion inserts a byte-identical mention',
    (tester) async {
      String? saved;
      final controller = AnthorumEditingController(
        source: '',
        onSourceChanged: (value) => saved = value,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      final queries = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnthorumRichEditor(
              controller: controller,
              onInsert: () async {},
              onMentionQuery: (query, kind) async {
                queries.add(query);
                return const [
                  MentionSuggestion(
                    id: 'FabricioMardel',
                    title: 'FabricioMardel',
                  ),
                ];
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('rich-journal-editor')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('rich-journal-editor')),
        '@Fer',
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();

      expect(queries, contains('Fer'));
      expect(
        find.byKey(const Key('autocomplete-mention-FabricioMardel')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const Key('autocomplete-mention-FabricioMardel')),
      );
      await tester.pumpAndSettle();

      final expectedSnippet = applyMagicEdit(
        '@Fer',
        const TextSelection(baseOffset: 0, extentOffset: 4),
        const MagicRequest(
          action: MagicAction.mention,
          id: 'FabricioMardel',
          value: 'FabricioMardel',
        ),
      ).text;
      expect(expectedSnippet, contains('#tylog.ref-note("FabricioMardel")'));
      expect(saved, contains(expectedSnippet));
      expect(find.byKey(const Key('autocomplete-mention-list')), findsNothing);
    },
  );

  testWidgets(
    'typing [[ completes a note into a plain ref-note (no @ prefix)',
    (tester) async {
      String? saved;
      final controller = AnthorumEditingController(
        source: '',
        onSourceChanged: (value) => saved = value,
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);
      AutocompleteTriggerKind? seenKind;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnthorumRichEditor(
              controller: controller,
              onInsert: () async {},
              onMentionQuery: (query, kind) async {
                seenKind = kind;
                return const [
                  MentionSuggestion(id: 'esp32-panel', title: 'ESP32 panel'),
                  MentionSuggestion(
                    id: 'esp32',
                    title: 'esp32',
                    kind: MentionKind.concept,
                  ),
                ];
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('rich-journal-editor')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const Key('rich-journal-editor')),
        '[[ESP',
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();

      expect(seenKind, AutocompleteTriggerKind.wikiLink);
      await tester.tap(
        find.byKey(const Key('autocomplete-mention-esp32-panel')),
      );
      await tester.pumpAndSettle();

      // Plain note reference — no leftover "[[" and no "@" prefix.
      expect(saved, contains('#tylog.ref-note("esp32-panel")[ESP32 panel]'));
      expect(saved, isNot(contains('[[')));
      expect(saved, isNot(contains('@')));
    },
  );

  testWidgets('typing [[Page#part links to that section', (tester) async {
    String? saved;
    final controller = AnthorumEditingController(
      source: '',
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
            onMentionQuery: (query, kind) async => const [
              MentionSuggestion(id: 'ch5', title: 'Evaluation'),
              MentionSuggestion(
                id: 'ch5',
                title: 'Evaluation › Usability',
                heading: 'Usability',
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('rich-journal-editor')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('rich-journal-editor')),
      '[[Evaluation#us',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    await tester.tap(
      find.byKey(const Key('autocomplete-mention-ch5#Usability')),
    );
    await tester.pumpAndSettle();
    expect(
      saved,
      contains(
        '#tylog.ref-note("ch5", heading: "Usability")[Evaluation › Usability]',
      ),
    );
  });

  testWidgets('typing [[ completes an existing tag into #tylog.tag', (
    tester,
  ) async {
    String? saved;
    final controller = AnthorumEditingController(
      source: '',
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
            onMentionQuery: (query, kind) async => const [
              MentionSuggestion(
                id: 'esp32',
                title: 'esp32',
                kind: MentionKind.concept,
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('rich-journal-editor')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('rich-journal-editor')),
      '[[esp',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    await tester.tap(find.byKey(const Key('autocomplete-mention-esp32')));
    await tester.pumpAndSettle();

    expect(saved, contains('#tylog.tag("esp32")'));
    expect(saved, isNot(contains('[[')));
  });

  test('collapsed strike/underline/mono style subsequently typed text', () {
    void checkPrefix(
      void Function(AnthorumEditingController) toggle,
      String open,
    ) {
      String? saved;
      final controller = AnthorumEditingController(
        source: _source,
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
          source: _source,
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
      source: _source,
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
      source: _source,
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

  AnthorumEditingController backspaceController(
    String source,
    List<Object> errors,
  ) => AnthorumEditingController(
    source: source,
    onSourceChanged: (_) {},
    onError: errors.add,
    onProtectedTap: (_) {},
  );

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

  test('backspace before a task under a list leaves the task', () {
    final errors = <Object>[];
    final c = backspaceController(
      '- a\n\n#anthorum.task(id: "t1", text: "Buy putty")',
      errors,
    );
    addTearDown(c.dispose);
    final original = c.text;
    final at = c.text.indexOf('☐');
    c.selection = TextSelection.collapsed(offset: at);
    c.value = TextEditingValue(
      text: c.text.replaceRange(at - 1, at, ''),
      selection: TextSelection.collapsed(offset: at - 1),
    );
    expect(errors, isEmpty);
    expect(c.text, original);
  });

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

  // Must-reject: a benign edit adjacent to a chip keeps the chip's source
  // (accept-and-resync must never silently corrupt a protected node). The
  // audit harness additionally proves the ~0.1% residual reverts are exactly
  // the protected-altering edits.
  test('typing next to a link chip preserves the chip source', () {
    final errors = <Object>[];
    final c = AnthorumEditingController(
      source: 'see #link("https://x.com")[x] end',
      onSourceChanged: (_) {},
      onError: errors.add,
      onProtectedTap: (_) {},
    );
    addTearDown(c.dispose);
    final end = c.text.length;
    c.selection = TextSelection.collapsed(offset: end);
    c.value = TextEditingValue(
      text: c.text.replaceRange(end, end, '!'),
      selection: TextSelection.collapsed(offset: end + 1),
    );
    expect(errors, isEmpty);
    expect(
      c.document.toSource(validate: false),
      contains('#link("https://x.com")'),
      reason: 'the protected link must survive an adjacent edit',
    );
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
      source: _source,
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
      source: _source,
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

  test('insertTasks creates one checkbox line per entry and round-trips', () {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: 'start\n\n',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);

    controller.selection = TextSelection.collapsed(
      offset: controller.text.length,
    );
    controller.insertTasks([
      (id: 't1', text: 'milk'),
      (id: 't2', text: 'milk'),
      (id: 't3', text: 'bread'),
    ]);

    expect(controller.text, contains('☐ milk'));
    expect(controller.text, contains('☐ bread'));
    expect(saved.last, contains('#tylog.task('));
    expect(saved.last, contains('id: "t1"'));
    expect(saved.last, contains('id: "t2"'));
    expect(saved.last, contains('id: "t3"'));

    // Reconstruct from saved source and verify text is identical (modulo the
    // synthetic trailing empty paragraph, which is not serialized).
    final reloaded = AnthorumEditingController(
      source: saved.last,
      onSourceChanged: (_) {},
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(reloaded.dispose);

    expect(reloaded.text, controller.text.trimRight());
  });

  test(
    'insertTasks over a selection overlapping an existing task reports error '
    'and leaves document unchanged',
    () {
      final errors = <Object>[];
      final taskSource =
          '#tylog.task(\n'
          '  id: "t1",\n'
          '  text: "Existing task",\n'
          '  due: none,\n'
          '  project: none,\n'
          ')\n\n'
          'Some notes here';
      final controller = AnthorumEditingController(
        source: taskSource,
        onSourceChanged: (_) {},
        onError: errors.add,
        onProtectedTap: (_) {},
      );
      addTearDown(controller.dispose);

      final before = controller.text;
      // Select from within task text into the paragraph
      final selectionStart = before.indexOf('task');
      final selectionEnd = before.indexOf('notes') + 2;

      controller.selection = TextSelection(
        baseOffset: selectionStart,
        extentOffset: selectionEnd,
      );
      controller.insertTasks([(id: 'new', text: 'new task')]);

      expect(errors, isNotEmpty);
      expect(controller.text, before);
      expect(controller.document.toSource(), taskSource);
    },
  );

  // A `#` inside a raw backtick span is not a call — _parseInline never parses
  // markup in there. The editability gate did not know that, so a password
  // like `uW!w9AfvTQU3SS#77` collapsed the whole note into one special
  // box, hiding an entire day's journal.
  test('a # inside backticks keeps the block editable', () {
    final document = AnthorumDocument.parse(r'pswrd `uW!w9AfvTQU3SS#77` end');

    expect(document.blocks.single.style, AnthorumBlockStyle.paragraph);
    expect(document.visibleText, 'pswrd uW!w9AfvTQU3SS#77 end');
    expect(document.toSource(), r'pswrd `uW!w9AfvTQU3SS#77` end');
  });

  test('an unclosed backtick still guards the # as before', () {
    // No closing backtick means no raw span, so the bare `#` must still make
    // the block protected rather than silently parsing as a call.
    final document = AnthorumDocument.parse('a `b #c');
    expect(document.blocks.single.style, AnthorumBlockStyle.protected);
  });

  test('a link chip labelled with its own URL is shortened for display', () {
    const source =
        '#link("https://www.ispo.com/en/promotion/ispo-award-winner-peak-design'
        '-outdoor-backpack-45l?utm_medium=paid")'
        '[https://www.ispo.com/en/promotion/ispo-award-winner-peak-design'
        '-outdoor-backpack-45l?utm_medium=paid]';
    final document = AnthorumDocument.parse(source);
    final atom = document.blocks.single.parts.firstWhere((p) => p.isAtom);

    expect(atom.label, 'ispo.com/ispo-award-winner-peak-design-o…');
    expect(atom.label!.length, lessThan(48));
    // Display only — the source must survive untouched.
    expect(document.toSource(), source);
  });

  test('a short or authored link label is left alone', () {
    final short = AnthorumDocument.parse(
      '#link("https://ex.com/a")[click here]',
    );
    expect(
      short.blocks.single.parts.firstWhere((p) => p.isAtom).label,
      'click here',
    );
    // Long, but not a link: an authored body stays fully readable.
    final step = AnthorumDocument.parse(
      '#step[${'a really long authored body ' * 3}]',
    );
    expect(
      step.blocks.single.parts.firstWhere((p) => p.isAtom).label!.length,
      greaterThan(48),
    );
  });

  // The bracket grammar used to be `[^\]]*`, which stops at the first `]`
  // whatever precedes it. A title carrying `\]` therefore matched only half of
  // itself: the chip showed a truncated label ending in a stray backslash, and
  // the leftover `]` was rendered as text beside it. Three such labels in the
  // vault, in two notes.
  test('an atom label survives escaped brackets', () {
    const source =
        r'#tylog.ref-note("md-82c2")[Know in 90 Minutes \[2026 Edition\]]';

    final document = AnthorumDocument.parse(source);
    final parts = document.blocks.single.parts;

    expect(
      document.visibleText,
      '\uFFFC',
      reason: 'no stray `]` beside the chip',
    );
    expect(parts.where((part) => part.isAtom), hasLength(1));
    expect(parts.single.label, 'Know in 90 Minutes [2026 Edition]');
    expect(document.toSource(validate: false), source);
  });

  test('a passage chip shows its page and quote, not its id', () {
    const source =
        '#tylog.passage(id: "baddeley2000-p4-a3f", page: 4, quote: "the episodic \\"buffer\\"", prefix: "", suffix: "", comment: none)';

    final document = AnthorumDocument.parse(source);
    final parts = document.blocks.single.parts;

    expect(parts.where((part) => part.isAtom), hasLength(1));
    expect(parts.single.label, 'p. 4: “the episodic "buffer"”');
    expect(document.toSource(validate: false), source);
  });

  // Genuinely nested: `#link(...)[#link(...)[…]]`. One atom, not a truncated
  // one trailing a stray bracket.
  test('an atom label survives one level of nesting', () {
    const source =
        r'#link("https://a.example/x")[#link("https://b.example/y")[Image: 1]]';

    final document = AnthorumDocument.parse(source);

    expect(document.visibleText, '\uFFFC');
    expect(document.blocks.single.parts, hasLength(1));
    expect(document.toSource(validate: false), source);
  });
}
