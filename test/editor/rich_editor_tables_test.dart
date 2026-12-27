import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';

void main() {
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
    expect(
      markdownTableSource('a | b\n--- | ---\nx | y | keep me'),
      '#table(\n  columns: 3,\n  [*a*], [*b*], [],\n  [x], [y], [keep me],\n)',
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
}
