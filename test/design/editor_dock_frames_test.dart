import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum_ui/ds/constants.dart';

import 'support/frame_digest.dart';
import 'support/frame_spec.dart';
import 'support/screen_compare.dart';

Future<void> _pump(
  WidgetTester tester,
  Brightness brightness,
  Size size,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final controller = AnthorumEditingController(
    source: 'Milk, eggs and bread for the weekend.',
    onSourceChanged: (_) {},
    onError: (e) => fail('$e'),
    onProtectedTap: (_) {},
  );
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: anthorumTheme(brightness),
      home: Scaffold(
        body: AnthorumRichEditor(controller: controller, onInsert: () async {}),
      ),
    ),
  );
  await tester.tap(find.byType(EditableText).first);
  await tester.pumpAndSettle();
}

List<String> _dockTooltips(WidgetTester tester) => tester
    .widgetList<Tooltip>(find.byType(Tooltip))
    .map((t) => t.message ?? '')
    .toList();

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('note_editing_dock ${brightness.name} frame', (tester) async {
      await _pump(tester, brightness, const Size(360, 800));
      final result = compareScreen(
        tester,
        frameDigest(frameSpec('note_editing_dock', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      expect(_dockTooltips(tester), [
        'Add to page',
        'Undo',
        'Indent',
        'Outdent',
        'Bold',
        'Bulleted list',
        'More formatting',
      ]);
    });

    testWidgets('note_editing_more ${brightness.name} frame', (tester) async {
      await _pump(tester, brightness, const Size(360, 800));
      await tester.tap(find.byTooltip('More formatting'));
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(frameSpec('note_editing_more', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
    });

    testWidgets('note_editing_dock_desktop ${brightness.name} frame', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await _pump(tester, brightness, const Size(1280, 800));
        final result = compareScreen(
          tester,
          frameDigest(frameSpec('note_editing_dock_desktop', brightness)),
          brightness: brightness,
          // The word beside the plus sits a little lower than H1.
          unordered: const {'Add'},
        );
        expect(result.ok, isTrue, reason: result.toString());
        expect(_dockTooltips(tester), [
          'Add to page',
          'Undo',
          'Heading 1',
          'Bold (Ctrl+B)',
          'Italic (Ctrl+I)',
          'Bulleted list',
          'More formatting',
        ]);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
