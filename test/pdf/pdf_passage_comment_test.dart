import 'package:anthorum/pdf/pdf_reader_screen.dart';
import 'package:anthorum_core/scanner.dart' show Passage;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The every-button walk of 24 December 2026: the dialog's text field was
/// disposed while the dialog still faded out, and the reader broke.
void main() {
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

  testWidgets('Actions on "Passage saved" works after the reader is left', (
    tester,
  ) async {
    final comments = <String?>[];
    final made = <String>[];
    const passage = Passage(id: 'p1', page: 1, quote: 'Stairs');
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: const Scaffold(body: Text('The page')),
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    for (final choice in ['Comment', 'New page from passage']) {
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => PdfReaderScreen(
            bytes: Uint8List(0),
            path: 'research/stairs.pdf',
            database: null,
            onSavePassage: (_) async => true,
            onCommentPassage: (_, comment) async {
              comments.add(comment);
              return true;
            },
            onNewNoteFromPassage: (passage) => made.add(passage.id),
          ),
        ),
      );
      await settle();
      (tester.state(find.byType(PdfReaderScreen)) as dynamic).showPassageSaved(
        passage,
      );
      await settle();
      navigator.currentState!.pop();
      await settle();
      expect(find.byType(PdfReaderScreen), findsNothing);
      await tester.tap(find.text('Actions'));
      await settle();
      // The passage is saved already: the way out does not say Cancel.
      expect(find.text('Cancel'), findsNothing);
      expect(find.text('Done'), findsOneWidget);
      await tester.tap(find.text(choice));
      await settle();
      if (choice == 'Comment') {
        await tester.enterText(find.byType(TextField).last, 'Which?');
        await tester.tap(find.text('Save'));
        await settle();
        expect(find.text('Comment saved'), findsOneWidget);
        // The next message waits until this one is gone.
        await tester.pump(const Duration(seconds: 4));
        await settle();
      }
    }
    expect(comments, ['Which?']);
    expect(made, ['p1']);
  });

  testWidgets('a comment that can not be saved says so and is kept, also after '
      'the reader is left', (tester) async {
    final asked = <String?>[];
    final navigator = GlobalKey<NavigatorState>();
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: const Scaffold(body: Text('The page')),
      ),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => PdfReaderScreen(
          bytes: Uint8List(0),
          path: 'research/stairs.pdf',
          database: null,
          onSavePassage: (_) async => true,
          onCommentPassage: (_, comment) async {
            asked.add(comment);
            if (asked.length == 1) return false;
            if (asked.length == 2) throw StateError('full disk');
            return true;
          },
        ),
      ),
    );
    await settle();
    (tester.state(find.byType(PdfReaderScreen)) as dynamic).showPassageSaved(
      const Passage(id: 'p1', page: 1, quote: 'Stairs'),
    );
    await settle();
    navigator.currentState!.pop();
    await settle();
    await tester.tap(find.text('Actions'));
    await settle();
    await tester.tap(find.text('Comment'));
    await settle();
    await tester.enterText(find.byType(TextField).last, 'Which harbour?');
    for (var failed = 0; failed < 2; failed++) {
      await tester.tap(find.text('Save'));
      await settle();
      expect(find.text('Could not save comment.'), findsOneWidget);
      // It stays open with the words that were typed.
      await tester.pump(const Duration(seconds: 10));
      expect(find.text('Which harbour?'), findsOneWidget);
    }
    await tester.tap(find.text('Save'));
    await settle();
    expect(find.text('Comment saved'), findsOneWidget);
    expect(asked, List.filled(3, 'Which harbour?'));
  });
}
