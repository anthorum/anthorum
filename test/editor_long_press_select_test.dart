// Phone bug 2026-12-15: in Edit mode a long press to select text popped the
// soft keyboard up, the page scrolled to make room and the selection was
// lost. A touch on the unfocused editor now focuses it with no keyboard
// (TextInputType.none); a tap to type brings the keyboard back.
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';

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

String? _inputType(WidgetTester tester) =>
    (tester.testTextInput.setClientArgs?['inputType'] as Map?)?['name']
        as String?;

void main() {
  testWidgets('long press on the unfocused editor selects without keyboard', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final controller = await _pump(tester);
      final field = find.byKey(const Key('rich-journal-editor'));
      await tester.longPressAt(tester.getTopLeft(field) + const Offset(40, 20));
      await tester.pumpAndSettle();

      expect(tester.testTextInput.hasAnyClients, isTrue);
      expect(_inputType(tester), 'TextInputType.none');
      expect(controller.selection.isCollapsed, isFalse);

      // A tap to type turns the keyboard back on.
      final log = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.textInput,
        (call) async {
          log.add(call);
          return null;
        },
      );
      await tester.tapAt(tester.getTopLeft(field) + const Offset(60, 20));
      await tester.pumpAndSettle();
      expect(
        log.where((c) => c.method == 'TextInput.updateConfig'),
        isNotEmpty,
      );
      final config =
          log.lastWhere((c) => c.method == 'TextInput.updateConfig').arguments
              as Map;
      expect((config['inputType'] as Map)['name'], 'TextInputType.multiline');
      expect(log.where((c) => c.method == 'TextInput.show'), isNotEmpty);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a tap on the unfocused editor opens the keyboard as before', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await _pump(tester);
      final field = find.byKey(const Key('rich-journal-editor'));
      await tester.tapAt(tester.getTopLeft(field) + const Offset(40, 20));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.hasAnyClients, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
