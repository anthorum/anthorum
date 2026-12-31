import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/widgets/virtual_plain_editor.dart';

void main() {
  testWidgets('builds visible rows and keeps undo working', (tester) async {
    final source = List.generate(220, (i) => 'paragraph $i').join('\n\n');
    var changed = source;
    final key = GlobalKey<VirtualPlainEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 600,
            child: VirtualPlainEditor(
              key: key,
              source: source,
              onChanged: (value) => changed = value,
            ),
          ),
        ),
      ),
    );

    expect(find.byType(TextField), findsAtLeastNWidgets(1));
    expect(find.byType(TextField).evaluate().length, lessThan(220));
    await tester.enterText(find.byType(TextField).first, 'edited');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 320));
    expect(changed, startsWith('edited'));
    key.currentState!.undo();
    await tester.pump();
    expect(changed, source);
  });

  testWidgets('the cursor finds its line after Enter was typed', (
    tester,
  ) async {
    final key = GlobalKey<VirtualPlainEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 400,
            child: VirtualPlainEditor(
              key: key,
              source: 'one\ntwo\nthree',
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).first, 'one\nnew\nmore');
    // In "more", then in "three", the last line.
    for (final (at, field, offset) in [(9, 0, 9), (20, 2, 3)]) {
      key.currentState!.goTo(at);
      await tester.pumpAndSettle();
      final box = tester.widgetList<TextField>(find.byType(TextField));
      expect(box.elementAt(field).controller!.selection.baseOffset, offset);
    }
  });

  testWidgets('typing without a pause is handed over every 2 seconds', (
    tester,
  ) async {
    var changed = 'one';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 200,
            child: VirtualPlainEditor(
              source: 'one',
              onChanged: (value) => changed = value,
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 21; i++) {
      await tester.enterText(find.byType(TextField).first, 'typed $i');
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(changed, startsWith('typed'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(changed, 'typed 20');
  });

  testWidgets('coalesces rapid edits into one undo snapshot', (tester) async {
    var changed = 'one';
    final key = GlobalKey<VirtualPlainEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 200,
            child: VirtualPlainEditor(
              key: key,
              source: 'one',
              onChanged: (value) => changed = value,
            ),
          ),
        ),
      ),
    );
    final field = find.byType(TextField).first;
    await tester.enterText(field, 'two');
    await tester.enterText(field, 'three');
    key.currentState!.undo();
    await tester.pump();
    expect(changed, 'one');
  });

  testWidgets('a newer text keeps what was typed just before it', (
    tester,
  ) async {
    var changed = '';
    Widget page(String source) => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          height: 200,
          child: VirtualPlainEditor(
            source: source,
            onChanged: (value) => changed = value,
          ),
        ),
      ),
    );
    await tester.pumpWidget(page('one\ntwo\nthree'));
    await tester.enterText(find.byType(TextField).first, 'one, typed');
    // Not handed over yet: the page still holds the old text.
    expect(changed, isEmpty);
    await tester.pumpWidget(page('one\ntwo\nthree, from the phone'));
    await tester.pumpWidget(page('one\ntwo\nthree, from the phone'));
    await tester.pump(const Duration(milliseconds: 1));
    expect(changed, 'one, typed\ntwo\nthree, from the phone');
    expect(find.text('one, typed'), findsOneWidget);
  });

  testWidgets('undo and redo go to a change that is off screen', (
    tester,
  ) async {
    final source = List.generate(
      400,
      (i) => 'paragraph $i ${'word ' * (i % 60)}',
    ).join('\n\n');
    final key = GlobalKey<VirtualPlainEditorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VirtualPlainEditor(key: key, source: source, onChanged: (_) {}),
        ),
      ),
    );
    void onScreen(String text, int caret) {
      final field = find.byWidgetPredicate(
        (widget) => widget is EditableText && widget.focusNode.hasFocus,
      );
      final line = tester.widget<EditableText>(field);
      expect(line.controller.text, text);
      expect(line.controller.selection.extentOffset, caret);
      expect(tester.getRect(field).top, inInclusiveRange(-1, 600));
      expect(tester.getRect(field).bottom, lessThanOrEqualTo(601));
    }

    final line = find.byType(EditableText).at(4);
    final before = tester.widget<EditableText>(line).controller.text;
    await tester.showKeyboard(line);
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: 'new $before',
        selection: const TextSelection.collapsed(offset: 4),
      ),
    );
    await tester.pump(const Duration(milliseconds: 320));
    final list = find.byType(CustomScrollView);
    for (final undo in [true, false, true]) {
      await tester.drag(list, const Offset(0, -9000));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(EditableText).at(5));
      await tester.pumpAndSettle();
      undo ? key.currentState!.undo() : key.currentState!.redo();
      await tester.pumpAndSettle();
      undo ? onScreen(before, 0) : onScreen('new $before', 4);
    }

    // The other way: a change far below, seen from the top.
    await tester.drag(list, const Offset(0, -9000));
    await tester.pumpAndSettle();
    final low = find.byType(EditableText).at(3);
    final text = tester.widget<EditableText>(low).controller.text;
    await tester.enterText(low, '$text!');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.drag(list, const Offset(0, 90000));
    await tester.pumpAndSettle();
    key.currentState!.undo();
    await tester.pumpAndSettle();
    onScreen(text, text.length);
  });

  testWidgets('a change from elsewhere leaves the caret on its line', (
    tester,
  ) async {
    final key = GlobalKey<VirtualPlainEditorState>();
    var changed = '';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VirtualPlainEditor(
            key: key,
            source: 'one\nlast',
            onChanged: (value) => changed = value,
          ),
        ),
      ),
    );
    await tester.showKeyboard(find.byType(TextField).first);
    // Enter was pressed: one field holds two lines.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'one\nnew',
        selection: TextSelection.collapsed(offset: 7),
      ),
    );
    await tester.pump();
    key.currentState!
      ..flush()
      ..takeSource('one, two\nnew\nlast');
    await tester.pump();
    TextEditingValue focused() => tester
        .widget<EditableText>(
          find.byWidgetPredicate(
            (w) => w is EditableText && w.focusNode.hasFocus,
          ),
        )
        .controller
        .value;
    expect(focused().text, 'new');
    expect(focused().selection.extentOffset, 3);
    // A key still pressed on the older text lands there too.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'one\nnew!',
        selection: TextSelection.collapsed(offset: 8),
      ),
    );
    await tester.pump(const Duration(milliseconds: 320));
    expect(changed, 'one, two\nnew!\nlast');
  });
}
