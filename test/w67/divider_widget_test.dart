import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';

const _plain = 'Above\n\n#line(length: 100%)\n\nBelow\n';
const _dashed =
    'Above\n\n#line(length: 100%, stroke: (thickness: 2pt, dash: "dashed"))\n\nBelow\n';

void main() {
  testWidgets('editor draws divider-line, not a chip (W67.C-5)', (
    tester,
  ) async {
    for (final source in [_plain, _dashed]) {
      String? opened;
      final controller = AnthorumEditingController(
        source: source,
        onSourceChanged: (_) {},
        onError: (error) => fail('$error'),
        onProtectedTap: (id) => opened = id,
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
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('divider-line')), findsOneWidget);
      expect(find.text('Reference'), findsNothing);
      expect(find.text('Divider'), findsNothing);
      expect(controller.document.toSource(), source);
      await tester.tap(find.byKey(const Key('divider-line')));
      expect(opened, isNotNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Read view draws divider-line and never the raw source', (
    tester,
  ) async {
    for (final source in [_plain, _dashed]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AnthorumReadView(source: source)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('divider-line')), findsOneWidget);
      expect(find.textContaining('#line'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
