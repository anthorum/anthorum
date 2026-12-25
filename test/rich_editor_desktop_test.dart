import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';

/// Desktop round 2026-12-17: tooltips name the shortcuts, Ctrl+B formats,
/// the highlight tooltip names a mouse action, and a wide window keeps the
/// note at a reading width.
void main() {
  Future<AnthorumEditingController> pump(WidgetTester tester) async {
    final saved = <String>[];
    final controller = AnthorumEditingController(
      source: '= Day\n\nhello world\n',
      onSourceChanged: saved.add,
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
    return controller;
  }

  testWidgets('desktop tooltips name shortcuts and Ctrl+B makes bold', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = await pump(tester);
    final tips = tester
        .widgetList<Tooltip>(find.byType(Tooltip))
        .map((t) => t.message)
        .toList();
    expect(tips, contains('Bold (Ctrl+B)'));
    // Highlight and its colours sit under More since the compact dock
    // (desktop persona round 2026-12-17); shortcuts are named there too.
    expect(tips, contains('More formatting'));
    await tester.tap(find.byTooltip('More formatting'));
    await tester.pumpAndSettle();
    expect(find.text('Underline (Ctrl+U)'), findsOneWidget);
    expect(find.byKey(const Key('dock-more-colors')), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    final start = controller.text.indexOf('hello');
    controller.selection = TextSelection(
      baseOffset: start,
      extentOffset: start + 5,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(controller.document.toSource(), contains('#strong[hello]'));

    // a 1600 dp window: the note keeps its reading width
    final field = tester.getSize(find.byType(EditableText).first);
    expect(field.width, lessThanOrEqualTo(820));
    debugDefaultTargetPlatformOverride = null;
  });
}
