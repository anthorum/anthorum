import 'package:anthorum/controlled_editor.dart';
import 'package:anthorum/widgets/page_error.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> show(WidgetTester tester, String error) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: PageError(error: error, onExplain: () {}),
      ),
    ),
  );

  testWidgets('a page that takes too much says so, without Explain error', (
    tester,
  ) async {
    for (final reason in [
      'This page needs too much memory to draw',
      'This page takes too long to draw',
    ]) {
      await show(tester, 'Typst Compilation Errors:\n[ERROR] $reason');
      expect(find.textContaining('$reason, so Anthorum stopped'), findsOne);
      expect(find.text('Explain error'), findsNothing);
    }
  });

  testWidgets('a mistake in the text offers Explain error', (tester) async {
    const error = '[ERROR] 3:4 — unknown variable: foo';
    expect(plainTypstError(error), isNull);
    await show(tester, error);
    expect(find.text('Explain error'), findsOne);
  });
}
