import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';

import '../support/flashcards.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Flashcards against its FigCraft frames (ID.41).
void main() {
  for (final brightness in Brightness.values) {
    void frame(String name, Future<void> Function(WidgetTester) show) {
      // frame: flashcards_question, flashcards_answer, flashcards_done,
      // flashcards_empty
      testWidgets('$name ${brightness.name} frame', (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await show(tester);
        final spec =
            (jsonDecode(
                      File(
                        'design/figcraft/specs/${name}_${brightness.name}.json',
                      ).readAsStringSync(),
                    )
                    as Map)
                .cast<String, Object?>();
        final result = compareScreen(
          tester,
          frameDigest(spec),
          brightness: brightness,
        );
        expect(result.ok, isTrue, reason: result.toString());
      });
    }

    final theme = anthorumTheme(brightness);
    frame(
      'flashcards_question',
      (tester) => pumpFlashcards(tester, theme: theme),
    );
    frame('flashcards_answer', (tester) async {
      await pumpFlashcards(tester, theme: theme);
      await answerFlashcard(tester, 'Knew it');
      await tester.tap(find.text('Show answer'));
      await tester.pumpAndSettle();
    });
    frame('flashcards_done', (tester) async {
      await pumpFlashcards(tester, theme: theme);
      for (var i = 0; i < 3; i++) {
        await answerFlashcard(tester, 'Knew it');
      }
    });
    frame(
      'flashcards_empty',
      (tester) => pumpFlashcards(tester, theme: theme, lines: ''),
    );
  }
}
