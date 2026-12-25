import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/widgets/constants.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// The formatting dock against its FigCraft frames: about five tools and a
/// More menu (desktop persona round 2026-12-17). Phones keep Indent and
/// Outdent in the row (no Tab key, W48.15); desktops show Heading and Italic.
Map<String, Object?> _spec(String frame, Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/${frame}_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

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
        frameDigest(_spec('note_editing_dock', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      expect(_dockTooltips(tester), [
        'Add to note',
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
        frameDigest(_spec('note_editing_more', brightness)),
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
          frameDigest(_spec('note_editing_dock_desktop', brightness)),
          brightness: brightness,
        );
        expect(result.ok, isTrue, reason: result.toString());
        expect(_dockTooltips(tester), [
          'Add to note',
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
