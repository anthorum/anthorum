import 'package:anthorum/rich_editor.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<(AnthorumEditingController, ScrollController)> _pump(
  WidgetTester tester, {
  required bool inPage,
}) async {
  final controller = AnthorumEditingController(
    source: [
      for (var i = 0; i < 40; i++) '= Chapter $i\n\nSome words of chapter $i',
    ].join('\n\n'),
    onSourceChanged: (_) {},
    onError: (_) {},
    onProtectedTap: (_) {},
  );
  addTearDown(controller.dispose);
  final scroll = ScrollController();
  addTearDown(scroll.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: AnthorumRichEditor(
          controller: controller,
          onInsert: () async {},
          pageScroll: inPage ? scroll : null,
          below: inPage ? const [] : null,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (controller, scroll);
}

/// Holds the pointer still for [frames] frames.
Future<void> _hold(WidgetTester tester, int frames) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  final field = find.byKey(const Key('rich-journal-editor'));

  for (final inPage in [true, false]) {
    testWidgets(
      'a mouse held at the lower edge selects on (in a page: $inPage)',
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      (tester) async {
        final (controller, scroll) = await _pump(tester, inPage: inPage);
        double offset() => inPage
            ? scroll.offset
            : tester.widget<TextField>(field).scrollController!.offset;
        final view = tester.getRect(find.byType(AnthorumRichEditor));
        final from = tester.getTopLeft(field) + const Offset(60, 40);
        final mouse = await tester.startGesture(
          from,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await mouse.moveTo(Offset(from.dx + 40, view.center.dy));
        await _hold(tester, 10);
        final start = controller.selection.baseOffset;
        expect(offset(), 0, reason: 'not at the edge yet');

        await mouse.moveTo(Offset(from.dx + 40, view.bottom + 20));
        await _hold(tester, 60);
        final (reached, scrolled) = (
          controller.selection.extentOffset,
          offset(),
        );
        expect(scrolled, greaterThan(200));
        await _hold(tester, 60);
        expect(offset(), greaterThan(scrolled));
        expect(controller.selection.extentOffset, greaterThan(reached));
        expect(controller.selection.baseOffset, start);

        // Back at the upper edge the page comes back.
        final furthest = offset();
        await mouse.moveTo(Offset(from.dx + 40, view.top - 20));
        await _hold(tester, 60);
        expect(offset(), lessThan(furthest - 200));
        expect(controller.selection.baseOffset, start);

        await mouse.up();
        final rest = offset();
        await _hold(tester, 30);
        expect(offset(), rest, reason: 'the button is up');
      },
    );
  }

  testWidgets(
    'a selection handle held at the lower edge selects on',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      final (controller, scroll) = await _pump(tester, inPage: true);
      final view = tester.getRect(find.byType(AnthorumRichEditor));
      await tester.longPressAt(
        tester.getTopLeft(field) + const Offset(60, 100),
      );
      await tester.pumpAndSettle();
      final first = controller.selection;
      expect(first.isCollapsed, isFalse);

      final handle = find.descendant(
        of: find.byWidgetPredicate(
          (widget) => '${widget.runtimeType}' == '_SelectionHandleOverlay',
        ),
        matching: find.byType(CustomPaint),
      );
      final finger = await tester.startGesture(tester.getCenter(handle.last));
      await tester.pump();
      await finger.moveBy(const Offset(0, 60));
      await tester.pump();
      await finger.moveTo(Offset(200, view.bottom - 60));
      await _hold(tester, 5);
      await finger.moveTo(Offset(200, view.bottom - 2));
      await _hold(tester, 120);
      expect(scroll.offset, greaterThan(200));
      expect(controller.selection.start, first.start);
      expect(controller.selection.end, greaterThan(first.end + 200));
      await finger.up();
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'scrolling with a finger does not select',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      final (controller, scroll) = await _pump(tester, inPage: true);
      final view = tester.getRect(find.byType(AnthorumRichEditor));
      final finger = await tester.startGesture(view.center);
      await finger.moveTo(Offset(view.center.dx, view.top + 5));
      await _hold(tester, 30);
      final offset = scroll.offset;
      await _hold(tester, 30);
      expect(scroll.offset, offset);
      expect(controller.selection.isCollapsed, isTrue);
      await finger.up();
    },
  );
}
