import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart' show boardColumnLabel;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/rich_editor.dart';

void main() {
  test('ticking a task that is an item of a list keeps the item', () async {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: '- One\n  - #anthorum.task(id: "r", text: "R")\n',
      onSourceChanged: saved.add,
      onError: (error) => fail('$error'),
      onProtectedTap: (_) {},
    );
    addTearDown(controller.dispose);
    await controller.setTaskStatus(
      controller.document.blocks
          .firstWhere((b) => b.style == AnthorumBlockStyle.taskLine)
          .id,
      'done',
    );
    expect(saved.last, startsWith('- One\n  - #anthorum.task(id: "r"'));
    expect(saved.last, contains('status: "done"'));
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
  AnthorumEditingController backspaceController(
    String source,
    List<Object> errors,
  ) => AnthorumEditingController(
    source: source,
    onSourceChanged: (_) {},
    onError: errors.add,
    onProtectedTap: (_) {},
  );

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

  testWidgets('a task of a page that is only read stays as it is', (
    tester,
  ) async {
    final controller = AnthorumEditingController(
      source: '#tylog.task(id: "t1", text: "Ship it")\n',
      onSourceChanged: (value) => fail('changed: $value'),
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
            readOnly: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Task status'), warnIfMissed: false);
    controller.selection = const TextSelection.collapsed(offset: 0);
    controller.handleEditorTap(tasks: false);
    await tester.pumpAndSettle();
    expect(controller.document.toSource(), contains('Ship it'));
  });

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
}
