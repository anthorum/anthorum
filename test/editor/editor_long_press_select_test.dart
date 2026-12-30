// Phone bug 2026-12-15: in Edit mode a long press to select text popped the
// soft keyboard up, the page scrolled to make room and the selection was
// lost. A long press on the unfocused editor focuses it with no keyboard; a tap
// opens it.
// Phone bug 2026-12-28: a tap opened no keyboard on any page. Android reads the
// input type only in TextInput.setClient and does not know
// TextInput.updateConfig, so [_AndroidKeyboard] leaves it out too.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/rich_editor/drag_scroll.dart';

Future<AnthorumEditingController> _pump(WidgetTester tester) async {
  final controller = AnthorumEditingController(
    source: 'Some words to select on a phone\n\nA second paragraph',
    onSourceChanged: (_) {},
    onError: (_) {},
    onProtectedTap: (_) {},
  );
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: AnthorumRichEditor(controller: controller, onInsert: () async {}),
      ),
    ),
  );
  return controller;
}

/// The text input of Android's Flutter engine, as far as the keyboard goes.
class _AndroidKeyboard {
  _AndroidKeyboard(WidgetTester tester) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.textInput, (call) async {
      switch (call.method) {
        case 'TextInput.setClient':
          final config = (call.arguments as List)[1] as Map;
          type = (config['inputType'] as Map)['name'] as String;
        case 'TextInput.show':
          shown = type != null && type != 'TextInputType.none';
        case 'TextInput.hide':
          shown = false;
        case 'TextInput.clearClient':
          type = null;
          shown = false;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.textInput, null),
    );
  }

  String? type;
  bool shown = false;
}

final _field = find.byKey(const Key('rich-journal-editor'));

Future<void> _tap(WidgetTester tester, double x) async {
  final finger = await tester.startGesture(
    tester.getTopLeft(_field) + Offset(x, 20),
  );
  // A finger rests on the glass for some frames.
  await tester.pump(const Duration(milliseconds: 80));
  await finger.up();
  await tester.pumpAndSettle(const Duration(milliseconds: 500));
}

void main() {
  final phones = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });

  testWidgets('a tap on the unfocused editor opens the keyboard', (
    tester,
  ) async {
    final keyboard = _AndroidKeyboard(tester);
    await _pump(tester);
    await _tap(tester, 40);
    expect(keyboard.shown, isTrue);
  }, variant: phones);

  testWidgets('a long press selects without keyboard, a tap then opens it', (
    tester,
  ) async {
    final keyboard = _AndroidKeyboard(tester);
    final controller = await _pump(tester);
    await tester.longPressAt(tester.getTopLeft(_field) + const Offset(40, 20));
    await tester.pumpAndSettle();
    expect(controller.selection.isCollapsed, isFalse);
    expect(keyboard.shown, isFalse);

    await _tap(tester, 60);
    expect(keyboard.shown, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('after a scroll over the page, focus from code opens it', (
    tester,
  ) async {
    final keyboard = _AndroidKeyboard(tester);
    await _pump(tester);
    await tester.drag(_field, const Offset(0, -80));
    await tester.pumpAndSettle();
    expect(keyboard.shown, isFalse);

    tester.widget<TextField>(_field).focusNode!.requestFocus();
    await tester.pumpAndSettle();
    expect(keyboard.shown, isTrue);
  }, variant: phones);

  testWidgets('dragging a handle after a long press opens no keyboard', (
    tester,
  ) async {
    final keyboard = _AndroidKeyboard(tester);
    final controller = await _pump(tester);
    await tester.longPressAt(tester.getTopLeft(_field) + const Offset(40, 20));
    await tester.pumpAndSettle();
    final before = controller.selection;

    final editable = editableIn(tester.element(_field))!;
    final end = editable.localToGlobal(
      editable.getEndpointsForSelection(before).last.point,
    );
    final finger = await tester.startGesture(end + const Offset(6, 8));
    for (var i = 0; i < 6; i++) {
      await finger.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(controller.selection.end, greaterThan(before.end));
    await finger.up();
    await tester.pumpAndSettle();
    expect(controller.selection.end, greaterThan(before.end));
    expect(keyboard.shown, isFalse);
  }, variant: phones);

  testWidgets('a long press after Back closed the keyboard keeps it closed', (
    tester,
  ) async {
    final keyboard = _AndroidKeyboard(tester);
    final controller = await _pump(tester);
    await _tap(tester, 40);
    expect(keyboard.shown, isTrue);

    // Back hides the keyboard; the field keeps the focus.
    addTearDown(tester.view.resetViewInsets);
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    await tester.pumpAndSettle();
    keyboard.shown = false;
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_field).focusNode!.hasFocus, isTrue);
    final finger = await tester.startGesture(
      tester.getTopLeft(_field) + const Offset(40, 20),
    );
    // Frames pass while the finger rests on the glass.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 600));
    await finger.up();
    await tester.pumpAndSettle();
    expect(controller.selection.isCollapsed, isFalse);
    expect(keyboard.shown, isFalse);

    await _tap(tester, 60);
    expect(keyboard.shown, isTrue);
  }, variant: phones);

  testWidgets('a quick double tap selects a word and opens the keyboard', (
    tester,
  ) async {
    final keyboard = _AndroidKeyboard(tester);
    final controller = await _pump(tester);
    final word = tester.getTopLeft(_field) + const Offset(40, 20);
    // A busy phone hands over both taps at once, before the focus moved.
    final pointer = TestPointer(7);
    for (final ms in [0, 40, 120, 160]) {
      final time = Duration(milliseconds: ms);
      tester.binding.handlePointerEvent(
        ms % 120 == 0
            ? pointer.down(word, timeStamp: time)
            : pointer.up(timeStamp: time),
      );
    }
    await tester.pumpAndSettle(const Duration(milliseconds: 500));
    expect(controller.selection.isCollapsed, isFalse);
    expect(keyboard.shown, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a double tap opens it after another field had the keyboard', (
    tester,
  ) async {
    final keyboard = _AndroidKeyboard(tester);
    final controller = await _pump(tester);
    // The search field had it, and it closed again.
    addTearDown(tester.view.resetViewInsets);
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    await tester.pumpAndSettle();
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();

    // The second tap comes before the keyboard is on the screen.
    final word = tester.getTopLeft(_field) + const Offset(40, 20);
    await tester.tapAt(word);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(word);
    await tester.pumpAndSettle(const Duration(milliseconds: 500));
    expect(controller.selection.isCollapsed, isFalse);
    expect(keyboard.shown, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
