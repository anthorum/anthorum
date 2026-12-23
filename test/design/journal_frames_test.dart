// frames: main_journal, main_journal_wide
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/date_format.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/journal_vault.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// The frame's spec with its made-up days moved to the days before now: the
/// Journal always starts today.
Map<String, Object?> _spec(String frame, Brightness brightness) {
  var text = File(
    'design/figcraft/specs/${frame}_${brightness.name}.json',
  ).readAsStringSync();
  for (final (ago, day) in [
    'Tue 1 Dec',
    'Mon 30 Nov',
    'Sun 29 Nov',
    'Sat 28 Nov',
    'Fri 27 Nov',
  ].indexed) {
    text = text.replaceAll('"$day"', '"@$ago"');
    text = text.replaceAll('Today · $day', 'Today · @$ago');
  }
  for (var ago = 0; ago < 5; ago++) {
    text = text.replaceAll('@$ago', compactHumanDate(daysAgo(ago)));
  }
  if (frame == 'main_journal') {
    // The page opened in place keeps its table inside the paragraph, and its
    // text style sits one span deeper than the comparer reads: the test checks
    // that size itself.
    text = text.replaceAll(
      '"Read two papers on indexing.", "style": "bodyLarge"',
      r'"Read two papers on indexing.\n\n\uFFFC"',
    );
  }
  return (jsonDecode(text) as Map).cast<String, Object?>();
}

const _monday =
    'Spent the morning on the vault rebuild. The incremental pass is fast '
    'enough now.\n\nMore about it.\n';

const _papers =
    'Read two papers on indexing.\n\n'
    '#table(columns: 3, [Paper], [Status], [Next step], '
    '[Sparse retrieval], [Read], [Write summary], '
    '[Plain text at scale], [Reading], [Finish chapter 3])\n';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('main_journal ${brightness.name} frame', (tester) async {
      await openJournal(
        tester,
        // The test font is wider than the real one, so the page is longer.
        size: const Size(360, 1200),
        theme: anthorumTheme(brightness),
        days: {1: _monday, 2: _papers, 3: '', 4: 'Walk by the harbour.\n'},
      );
      await tester.tap(
        find.byKey(ValueKey('journal-arrow-${isoDay(daysAgo(2))}')),
      );
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(_spec('main_journal', brightness)),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      final opened = tester.widget<RichText>(
        find.byWidgetPredicate(
          (w) =>
              w is RichText &&
              w.text.toPlainText().startsWith('Read two papers on indexing.\n'),
        ),
      );
      expect(
        (opened.text as TextSpan).children!.first.style?.fontSize,
        kTypeTokens['bodyLarge']!.size,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('main_journal_wide ${brightness.name} frame', (tester) async {
      await openJournal(
        tester,
        size: const Size(1280, 800),
        theme: anthorumTheme(brightness),
        days: {
          0: 'Planning moved to 10:00. Bring the indexing numbers.',
          1: _monday,
          2: _papers,
          3: '',
        },
      );
      // The rail's Journal has the title's words, so it is checked by itself.
      final digest = frameDigest(_spec('main_journal_wide', brightness));
      digest.texts.removeAt(
        digest.texts.lastIndexWhere((text) => text.text == 'Journal'),
      );
      expect(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('Journal'),
        ),
        findsOneWidget,
      );
      final result = compareScreen(
        tester,
        digest,
        brightness: brightness,
        // The rail runs down the left, beside the page.
        unordered: const {'Library', 'Search', 'More'},
      );
      expect(result.ok, isTrue, reason: result.toString());
      await tester.pumpWidget(const SizedBox());
    });
  }
}
