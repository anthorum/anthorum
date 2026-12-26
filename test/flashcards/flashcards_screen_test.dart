import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/flashcards.dart';

void main() {
  testWidgets('one reviewed card comes back on a later day', (tester) async {
    const line = '- obrigado :: thank you';
    final storage = await pumpFlashcards(tester, lines: line);
    expect(find.text('obrigado'), findsOneWidget);
    expect(find.text('thank you'), findsNothing);
    await tester.tap(find.text('Show answer'));
    await tester.pumpAndSettle();
    expect(find.text('thank you'), findsOneWidget);
    expect(find.text('In 3 days'), findsOneWidget);
    await tester.tap(find.text('Knew it'));
    await tester.pumpAndSettle();
    expect(find.text('Done for today'), findsOneWidget);
    expect(find.text('The next cards come on 27 Dec.'), findsOneWidget);

    final due = FlashcardSchedule(await loadFlashcardReviews(storage)).due(
      flashcardsIn(
        const NoteRef(id: 'week-1', path: '', title: '', outgoingLinks: []),
        line,
      ).single.id,
    );
    expect(due, DateTime.utc(2026, 12, 27));

    // Opened again: nothing on the 26th, the card on the 27th.
    await pumpFlashcards(
      tester,
      lines: line,
      storage: storage,
      clock: () => DateTime(2026, 12, 26, 23),
    );
    expect(find.text('The next cards come tomorrow.'), findsOneWidget);
    await pumpFlashcards(
      tester,
      lines: line,
      storage: storage,
      clock: () => DateTime(2026, 12, 27, 7),
    );
    expect(find.text('Flashcards · 1'), findsOneWidget);
  });

  testWidgets('a forgotten card comes again in the same round', (tester) async {
    await pumpFlashcards(tester);
    await answerFlashcard(tester, 'Forgot');
    expect(find.text('Flashcards · 3'), findsOneWidget);
    expect(find.text('obrigado'), findsOneWidget);
    await answerFlashcard(tester, 'Knew it');
    await answerFlashcard(tester, 'Knew it');
    expect(find.text('bom dia'), findsOneWidget);
    await answerFlashcard(tester, 'Knew it');
    expect(find.text('The next cards come tomorrow.'), findsOneWidget);
  });

  testWidgets('Undo takes back the last answer', (tester) async {
    final storage = await pumpFlashcards(tester);
    expect(find.byTooltip('Undo last answer'), findsNothing);
    await answerFlashcard(tester, 'Forgot');
    await tester.tap(find.byTooltip('Undo last answer'));
    await tester.pumpAndSettle();
    // Back on the answer, to choose again.
    expect(find.text('good morning'), findsOneWidget);
    expect(find.byTooltip('Undo last answer'), findsNothing);
    await pumpFlashcards(tester, storage: storage);
    expect(find.text('Flashcards · 3'), findsOneWidget);
    expect(find.text('bom dia'), findsOneWidget);
  });

  testWidgets('the keyboard goes through the cards', (tester) async {
    await pumpFlashcards(tester);
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
    }
    expect(find.text('Done for today'), findsOneWidget);
  });

  testWidgets('a held key is one press', (tester) async {
    await pumpFlashcards(tester);
    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      await tester.sendKeyDownEvent(key);
      for (var i = 0; i < 9; i++) {
        await tester.sendKeyRepeatEvent(key);
        await tester.pump();
      }
      await tester.sendKeyUpEvent(key);
      await tester.pumpAndSettle();
    }
    // Enter showed the answer, Space gave one.
    expect(find.text('Flashcards · 2'), findsOneWidget);
    expect(find.text('Show answer'), findsOneWidget);
  });

  testWidgets('Open page goes to the page of the card', (tester) async {
    String? opened;
    await pumpFlashcards(tester, onOpenPage: (path) => opened = path);
    await tester.tap(find.byTooltip('Open page'));
    expect(opened, 'notes/week-1.typ');
  });

  testWidgets('a vault that cannot be written says so', (tester) async {
    await pumpFlashcards(
      tester,
      storage: MemoryVaultStorage()..readOnly = true,
    );
    await answerFlashcard(tester, 'Knew it');
    expect(find.text('Could not save the answer'), findsOneWidget);
    expect(find.byTooltip('Undo last answer'), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Flashcards · 3'), findsOneWidget);
  });

  testWidgets('a long card fits a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpFlashcards(
      tester,
      lines: '${'palavra ' * 30}:: ${'meaning ' * 60}',
    );
    await tester.tap(find.text('Show answer'));
    await tester.pumpAndSettle();
    expect(find.text('Knew it').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
