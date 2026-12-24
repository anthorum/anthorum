import 'dart:io';

import 'package:anthorum/pdf/pdf_reader_screen.dart';
import 'package:anthorum_core/scanner.dart' show Passage;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The every-button walk of 24 December 2026: the dialog's text field was
/// disposed while the dialog still faded out, and the reader broke.
void main() {
  test('password field has a label', () {
    final source = File('lib/pdf/pdf_reader_screen.dart').readAsStringSync();
    final field = source.substring(source.indexOf("key: const Key('pdf-password-field')"));
    expect(field.substring(0, field.indexOf('actions:')), contains("labelText: 'Password'"));
  });
  testWidgets('a comment on a passage is saved and the reader stays whole', (
    tester,
  ) async {
    final saved = <String?>[];
    // The reader waits for its document all the time, so no pumpAndSettle.
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        home: PdfReaderScreen(
          bytes: Uint8List(0),
          path: 'research/stairs.pdf',
          database: null,
          passages: const [
            Passage(id: 'stairs-p1', page: 1, quote: 'Stairs of the harbour'),
          ],
          onSavePassage: (_) async => true,
          onCommentPassage: (_, comment) async {
            saved.add(comment);
            return true;
          },
        ),
      ),
    );
    await settle();
    await tester.tap(find.byTooltip('Highlights'));
    await settle();
    await tester.tap(find.byTooltip('Passage actions'));
    await settle();
    await tester.tap(find.text('Comment').last);
    await settle();
    await tester.enterText(find.byType(TextField).last, 'Which harbour?');
    await tester.tap(find.text('Save'));
    await settle();
    expect(saved, ['Which harbour?']);
    expect(tester.takeException(), isNull);
  });
}
