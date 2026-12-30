import 'package:anthorum/widgets/virtual_plain_editor.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _source = [
  for (var i = 0; i < 400; i++) i.isOdd ? '' : 'line $i has some words',
].join('\n');

class _Page {
  final key = GlobalKey<VirtualPlainEditorState>();
  final scroll = ScrollController();
  String text = _source;
  String? clipboard;
  bool clipboardFails = false;

  VirtualPlainEditorState get state => key.currentState!;
  String get selected =>
      state.pageSelection.value?.textInside(text) ?? '(no page selection)';
}

Future<_Page> _pump(WidgetTester tester, {bool readOnly = false}) async {
  final page = _Page();
  addTearDown(page.scroll.dispose);
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        if (page.clipboardFails) throw PlatformException(code: 'too-large');
        page.clipboard = (call.arguments as Map)['text'] as String;
      }
      if (call.method == 'Clipboard.getData') return {'text': page.clipboard};
      if (call.method == 'Clipboard.hasStrings') {
        return {'value': page.clipboard != null};
      }
      return null;
    },
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: VirtualPlainEditor(
          key: page.key,
          source: _source,
          readOnly: readOnly,
          pageScroll: page.scroll,
          onChanged: (text) => page.text = text,
        ),
      ),
    ),
  );
  return page;
}

Finder _line(String text) => find.byWidgetPredicate(
  (widget) => widget is EditableText && widget.controller.text == text,
);

/// The left edge of [line] in the middle of its height.
Offset _at(WidgetTester tester, String line, [double dx = 0]) =>
    tester.getRect(_line(line)).centerLeft + Offset(dx, 0);

Future<void> _dragMouse(WidgetTester tester, Offset from, Offset to) async {
  final mouse = await tester.startGesture(from, kind: PointerDeviceKind.mouse);
  await tester.pump();
  await mouse.moveTo(from + const Offset(10, 0));
  await tester.pump();
  await mouse.moveTo(to);
  await tester.pump();
  await mouse.up();
  await tester.pumpAndSettle();
}

Future<void> _keys(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  LogicalKeyboardKey? hold,
}) async {
  if (hold != null) await tester.sendKeyDownEvent(hold);
  await tester.sendKeyEvent(key);
  if (hold != null) await tester.sendKeyUpEvent(hold);
  await tester.pumpAndSettle();
}

const _shift = LogicalKeyboardKey.shiftLeft;
const _cmd = LogicalKeyboardKey.metaLeft;

void main() {
  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  const l2 = 'line 2 has some words';
  const l6 = 'line 6 has some words';
  const all = 'line 2 has some words\n\nline 4 has some words\n\n';

  testWidgets('a mouse selects over lines and copies', variant: mac, (
    tester,
  ) async {
    final page = await _pump(tester);
    await _dragMouse(tester, _at(tester, l2), _at(tester, l6));
    expect(page.selected, all);
    await _keys(tester, LogicalKeyboardKey.keyC, hold: _cmd);
    expect(page.clipboard, all);
    expect(page.selected, all, reason: 'it stays after a copy');
    expect(page.text, _source);

    // Upwards as well.
    await tester.tapAt(_at(tester, l6), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(page.state.selectsPage, isFalse);
    await _dragMouse(tester, _at(tester, l6), _at(tester, l2));
    expect(page.selected, all);
  });

  testWidgets('text the clipboard did not take is not cut', variant: mac, (
    tester,
  ) async {
    final page = await _pump(tester);
    page.clipboardFails = true;
    await _dragMouse(tester, _at(tester, l2), _at(tester, l6));
    await _keys(tester, LogicalKeyboardKey.keyX, hold: _cmd);
    await tester.pump(const Duration(milliseconds: 320));
    expect(page.text, _source);
    expect(find.textContaining('copy the text'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 10));
  });

  testWidgets('cut, undo, redo, paste', variant: mac, (tester) async {
    final page = await _pump(tester);
    await _dragMouse(tester, _at(tester, l2), _at(tester, l6));
    await _keys(tester, LogicalKeyboardKey.keyX, hold: _cmd);
    await tester.pump(const Duration(milliseconds: 320));
    expect(page.clipboard, all);
    expect(page.text, _source.replaceFirst(all, ''));
    page.state.undo();
    await tester.pumpAndSettle();
    expect(page.text, _source);
    page.state.redo();
    await tester.pumpAndSettle();
    expect(page.text, _source.replaceFirst(all, ''));

    await _dragMouse(
      tester,
      _at(tester, l6),
      _at(tester, 'line 8 has some words'),
    );
    await _keys(tester, LogicalKeyboardKey.keyV, hold: _cmd);
    await tester.pump(const Duration(milliseconds: 320));
    expect(page.text, _source.replaceFirst('$all$l6\n\n', all));
  });

  testWidgets('typing and Backspace replace the selection', variant: mac, (
    tester,
  ) async {
    final page = await _pump(tester);
    await _dragMouse(tester, _at(tester, l2), _at(tester, l6));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'N',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 320));
    expect(page.text, _source.replaceFirst(all, 'N'));
    // The next letter goes on behind the first one.
    final line = tester.widget<EditableText>(
      find.byWidgetPredicate(
        (widget) => widget is EditableText && widget.focusNode.hasFocus,
      ),
    );
    expect(line.controller.text, 'N$l6');
    expect(line.controller.selection.extentOffset, 1);

    await _dragMouse(
      tester,
      _at(tester, 'N$l6'),
      _at(tester, 'line 8 has some words'),
    );
    await _keys(tester, LogicalKeyboardKey.backspace);
    await tester.pump(const Duration(milliseconds: 320));
    expect(page.text, _source.replaceFirst('$all$l6\n\n', ''));
  });

  testWidgets('Shift with the arrows and Cmd+A', variant: mac, (tester) async {
    final page = await _pump(tester);
    await tester.tapAt(_at(tester, l2), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    for (var i = 0; i < 4; i++) {
      await _keys(tester, LogicalKeyboardKey.arrowDown, hold: _shift);
    }
    expect(page.selected, all);
    await _keys(tester, LogicalKeyboardKey.arrowRight, hold: _shift);
    expect(page.selected, '${all}l');
    await _keys(tester, LogicalKeyboardKey.arrowUp, hold: _shift);
    await _keys(tester, LogicalKeyboardKey.arrowUp, hold: _shift);
    expect(page.selected, startsWith('line 2 has some words\n\n'));
    await _keys(tester, LogicalKeyboardKey.arrowLeft);
    expect(page.state.selectsPage, isFalse);

    await _keys(tester, LogicalKeyboardKey.keyA, hold: _cmd);
    expect(page.selected, _source);
    await _keys(tester, LogicalKeyboardKey.keyC, hold: _cmd);
    expect(page.clipboard, _source);
  });

  testWidgets('a mouse held at the edge selects on', variant: mac, (
    tester,
  ) async {
    final page = await _pump(tester);
    final from = _at(tester, l2);
    final mouse = await tester.startGesture(
      from,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveTo(from + const Offset(10, 100));
    await tester.pump();
    await mouse.moveTo(const Offset(100, 620));
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(page.scroll.offset, greaterThan(400));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(page.selected, startsWith(all));
    expect(page.selected.length, greaterThan(350));
  });

  testWidgets(
    'a page that is read only copies and changes nothing',
    variant: mac,
    (tester) async {
      final page = await _pump(tester, readOnly: true);
      await _dragMouse(tester, _at(tester, l2), _at(tester, l6));
      await _keys(tester, LogicalKeyboardKey.keyX, hold: _cmd);
      expect(page.clipboard, all);
      await _keys(tester, LogicalKeyboardKey.backspace);
      await tester.pump(const Duration(milliseconds: 320));
      expect(page.text, _source);
    },
  );

  testWidgets('a long press and its handle go over lines', variant: android, (
    tester,
  ) async {
    final page = await _pump(tester);
    await tester.longPressAt(_at(tester, l2, 20));
    await tester.pumpAndSettle();
    expect(page.state.selectsPage, isFalse, reason: 'one word, one line');
    expect(tester.testTextInput.isVisible, isFalse, reason: 'no keyboard');

    // The end handle hangs below the end of "line".
    final field = tester.state<EditableTextState>(_line(l2));
    expect(field.textEditingValue.selection.textInside(l2), 'line');
    final box = field.renderEditable;
    final end = box.localToGlobal(
      box.getLocalRectForCaret(const TextPosition(offset: 4)).bottomLeft,
    );
    final finger = await tester.startGesture(end + const Offset(8, 8));
    await tester.pump();
    final down = _at(tester, l6).dy - _at(tester, l2).dy;
    for (var i = 1; i <= 10; i++) {
      await finger.moveBy(Offset(0, down / 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(page.selected, '${all}line');

    // The menu copies; the handles stay.
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(page.clipboard, '${all}line');

    // The other handle, back down by two lines.
    final start = tester.getRect(_line(l2));
    final first = await tester.startGesture(
      Offset(
        start.left - 8,
        box.localToGlobal(Offset(0, box.size.height)).dy + 8,
      ),
    );
    await tester.pump();
    for (var i = 1; i <= 10; i++) {
      await first.moveBy(Offset(0, down / 20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await first.up();
    await tester.pumpAndSettle();
    expect(page.selected, 'line 4 has some words\n\nline');
    expect(tester.testTextInput.isVisible, isFalse, reason: 'no keyboard');

    // A finger still scrolls, and a tap ends it.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -60));
    await tester.pumpAndSettle();
    expect(page.scroll.offset, greaterThan(20));
    expect(page.state.selectsPage, isTrue);
    await tester.tapAt(_at(tester, 'line 8 has some words', 40));
    await tester.pumpAndSettle();
    expect(page.state.selectsPage, isFalse);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets(
    'a long press in one line offers Cut and Paste',
    variant: android,
    (tester) async {
      final page = await _pump(tester);
      await tester.longPressAt(_at(tester, l2, 20));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cut'));
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      expect(page.clipboard, 'line');
      expect(page.text, contains('\n 2 has some words\n'));

      await tester.longPressAt(_at(tester, 'line 4 has some words', 20));
      await tester.pumpAndSettle();
      page.clipboard = 'row';
      await tester.tap(find.text('Paste'));
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      expect(page.text, contains('row 4 has some words'));
    },
  );

  /// Selects with one press, from the third line down to the line [to].
  Future<_Page> selectByFinger(WidgetTester tester, String to) async {
    final page = await _pump(tester);
    final toY = _at(tester, to).dy;
    final from = _at(tester, l2, 20);
    final finger = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 600));
    for (var i = 1; i <= 10; i++) {
      await finger.moveTo(Offset(from.dx, from.dy + (toY - from.dy) * i / 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(page.state.selectsPage, isTrue);
    return page;
  }

  testWidgets(
    'the menu and the end of a selection stay above the screen keyboard',
    variant: android,
    (tester) async {
      addTearDown(tester.view.resetViewInsets);
      const low = 'line 10 has some words';
      final page = await selectByFinger(tester, low);
      expect(tester.getRect(_line(low)).top, greaterThan(300));
      expect(find.text('Copy'), findsOneWidget);
      for (final height in [100.0, 200.0, 300.0]) {
        tester.view.viewInsets = FakeViewPadding(
          bottom: height * tester.view.devicePixelRatio,
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('Copy')).bottom, lessThan(300));
      // With its handle, which hangs below the line.
      expect(tester.getRect(_line(low)).bottom, lessThan(275));
      await tester.tap(find.text('Copy'));
      expect(page.clipboard, page.selected);
    },
  );

  testWidgets('the menu at the upper edge leaves the start handle free', (
    tester,
  ) async {
    await _pump(tester);
    // From the first line to a line far below the screen.
    await tester.longPressAt(_at(tester, 'line 0 has some words', 20));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    final first = tester.getRect(_line('line 0 has some words'));
    // The handle hangs 24 px below the line.
    expect(
      tester.getRect(find.text('Copy')).top,
      greaterThan(first.bottom + 24),
    );
    expect(tester.getRect(find.text('Copy')).bottom, lessThan(600));
  }, variant: android);

  testWidgets('the menu goes when another screen covers the page', (
    tester,
  ) async {
    final page = await selectByFinger(tester, l6);
    expect(find.text('Cut'), findsOneWidget);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => const Text('Search')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Cut'), findsNothing);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('Cut'), findsNothing);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(page.state.selectsPage, isTrue);
    expect(page.text, _source);
  }, variant: android);

  testWidgets('the menu comes back after Select all and after a scroll', (
    tester,
  ) async {
    final page = await selectByFinger(tester, l6);
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    expect(page.selected, _source);
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(page.clipboard, _source);
    expect(find.text('Copy'), findsNothing);

    // A long press on the selection asks for it again.
    await tester.longPressAt(const Offset(200, 300));
    await tester.pumpAndSettle();
    expect(page.selected, _source);
    expect(find.text('Copy'), findsOneWidget);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -90));
    await tester.pumpAndSettle();
    expect(page.scroll.offset, greaterThan(20));
    expect(find.text('Copy'), findsOneWidget);
  }, variant: android);
}
