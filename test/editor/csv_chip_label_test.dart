import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';

const _source =
    '#tylog.attachment("/assets/students_fake.csv")[students_fake.csv]';

Future<void> _mount(
  WidgetTester tester,
  String? Function(String path)? attachmentLabel,
) async {
  final controller = AnthorumEditingController(
    source: _source,
    onSourceChanged: (_) {},
    onError: (error) => fail('$error'),
    onProtectedTap: (_) {},
    attachmentLabel: attachmentLabel,
  );
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: AnthorumRichEditor(controller: controller, onInsert: () async {}),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('csv chip shows the custom label', (tester) async {
    await _mount(
      tester,
      (path) => path.endsWith('.csv') ? 'students_fake.csv · 300 rows' : null,
    );
    expect(find.text('students_fake.csv · 300 rows'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('null label keeps the current chip text', (tester) async {
    await _mount(tester, (path) => null);
    expect(find.text('students_fake.csv'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
