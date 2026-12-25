import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/ds/library_toolbar.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

void main() {
  Future<void> pumpTexts(
    WidgetTester tester,
    List<Widget> children, {
    Brightness brightness = Brightness.light,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(brightness),
        home: Scaffold(body: Column(children: children)),
      ),
    );
    await tester.pumpAndSettle();
  }

  FrameDigest digest(List<FrameText> texts) =>
      FrameDigest(texts: texts, icons: const [], repeats: const {});

  FrameDigest digestWithOverlays(
    List<FrameText> texts,
    List<FrameText> overlays,
  ) {
    try {
      return Function.apply(FrameDigest.new, const [], {
            #texts: texts,
            #overlayTexts: overlays,
            #icons: const <String>[],
            #repeats: const <String, int>{},
          })
          as FrameDigest;
    } catch (error) {
      expect(error, isNull, reason: 'FrameDigest should accept overlayTexts');
      return digest(texts);
    }
  }

  testWidgets('finds digest texts in screen reading order', (tester) async {
    await pumpTexts(tester, const [Text('A'), Text('intervening'), Text('B')]);
    expect(
      compareScreen(tester, digest(const [FrameText('A'), FrameText('B')])).ok,
      isTrue,
    );
  });

  testWidgets('joins title and count only when they share a row', (
    tester,
  ) async {
    final rosterDigest = digest(const [FrameText('Roster · 4')]);

    await pumpTexts(tester, const [
      Row(children: [Text('Roster'), Text(' · 4')]),
    ]);
    expect(compareScreen(tester, rosterDigest).ok, isTrue);

    await pumpTexts(tester, const [Text('Roster'), Text(' · 5')]);
    expect(compareScreen(tester, rosterDigest).missing, ['Roster · 4']);
  });

  testWidgets('matches a top-positioned modal sheet as overlay text', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                const Text('Card'),
                TextButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => const Align(
                      alignment: Alignment.topCenter,
                      child: Material(child: Text('Sheet')),
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    final result = compareScreen(
      tester,
      digestWithOverlays(const [FrameText('Card')], const [FrameText('Sheet')]),
    );
    expect(result.ok, isTrue);
  });

  testWidgets('finds SnackBar and dialog text as overlay text', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: const Text('Page'),
            floatingActionButton: FloatingActionButton(
              onPressed: () => ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('Snack'))),
              child: const Text('Show snack'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Show snack'));
    await tester.pump();

    expect(
      compareScreen(
        tester,
        digestWithOverlays(const [], const [FrameText('Snack')]),
      ).ok,
      isTrue,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => const AlertDialog(content: Text('Dialog text')),
              ),
              child: const Text('Show dialog'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Show dialog'));
    await tester.pumpAndSettle();

    expect(
      compareScreen(
        tester,
        digestWithOverlays(const [], const [FrameText('Dialog text')]),
      ).ok,
      isTrue,
    );
  });

  testWidgets('a record side panel text is overlay text, not body text', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: Column(
            children: const [
              Text('Shared'),
              KeyedSubtree(
                key: Key('record-side-panel'),
                child: Text('Shared'),
              ),
            ],
          ),
        ),
      ),
    );

    expect(
      compareScreen(
        tester,
        digestWithOverlays(
          const [FrameText('Shared')],
          const [FrameText('Shared')],
        ),
      ).ok,
      isTrue,
    );
  });

  testWidgets('reports a digest text found only before the previous match', (
    tester,
  ) async {
    await pumpTexts(tester, const [Text('B'), Text('A')]);
    expect(
      compareScreen(
        tester,
        digest(const [FrameText('A'), FrameText('B')]),
      ).missing,
      ['B'],
    );
  });

  testWidgets(
    'allows selected out-of-order screen text without changing default order',
    (tester) async {
      await pumpTexts(tester, const [Text('B'), Text('A')]);
      final frame = digest(const [FrameText('A'), FrameText('B')]);

      ScreenCompare? unorderedResult;
      try {
        unorderedResult =
            Function.apply(
                  compareScreen,
                  [tester, frame],
                  {
                    #unordered: const {'B'},
                  },
                )
                as ScreenCompare;
      } on NoSuchMethodError {
        // The unordered option is added by the implementation task.
      }
      expect(unorderedResult, isNotNull);
      expect(unorderedResult!.ok, isTrue);
      expect(compareScreen(tester, frame).missing, ['B']);
    },
  );

  testWidgets('accepts present text with matching styles and colours', (
    tester,
  ) async {
    await pumpTexts(tester, const [Text('Header')]);
    expect(
      compareScreen(tester, digest(const [FrameText('Header')])).ok,
      isTrue,
    );
  });

  testWidgets('finds values inside text fields', (tester) async {
    final controller = TextEditingController(text: 'Phone');
    addTearDown(controller.dispose);

    await pumpTexts(tester, [TextField(controller: controller)]);

    expect(
      compareScreen(tester, digest(const [FrameText('Phone')])).ok,
      isTrue,
    );
  });

  testWidgets('matches a counted chip against its label in the frame digest', (
    tester,
  ) async {
    await pumpTexts(tester, const [
      LibraryFilterChip(
        label: 'All',
        count: 89,
        selected: false,
        onSelected: _ignoreSelection,
      ),
    ]);
    final chipDigest = frameDigest({
      'body': [
        {'t': 'chip', 'v': 'All', 'count': 89},
      ],
    });

    expect(find.text('All · 89'), findsOneWidget);
    expect(compareScreen(tester, chipDigest).ok, isTrue);
  });

  testWidgets(
    'matches an uncounted chip label when the screen appends a count',
    (tester) async {
      final recentDigest = frameDigest({
        'body': [
          {'t': 'chip', 'v': 'Recent'},
        ],
      });

      await pumpTexts(tester, const [
        LibraryFilterChip(
          label: 'Recent',
          count: 2,
          selected: false,
          onSelected: _ignoreSelection,
        ),
      ]);
      expect(compareScreen(tester, recentDigest).ok, isTrue);

      await pumpTexts(tester, const [Text('Recent2')]);
      expect(compareScreen(tester, recentDigest).missing, ['Recent']);
    },
  );

  testWidgets('compares the effective font size to the named type token', (
    tester,
  ) async {
    await pumpTexts(tester, [
      Builder(
        builder: (context) =>
            Text('Header', style: Theme.of(context).textTheme.bodyLarge),
      ),
    ]);
    expect(
      compareScreen(
        tester,
        digest(const [FrameText('Header', style: 'labelSmall')]),
      ).styleMismatches,
      ['Header: labelSmall'],
    );

    await pumpTexts(tester, [
      Builder(
        builder: (context) =>
            Text('Header', style: Theme.of(context).textTheme.labelSmall),
      ),
    ]);
    expect(
      compareScreen(
        tester,
        digest(const [FrameText('Header', style: 'labelSmall')]),
      ).ok,
      isTrue,
    );
  });

  testWidgets('compares palette colours in the requested brightness', (
    tester,
  ) async {
    await pumpTexts(tester, [
      Builder(
        builder: (context) => Text(
          'Header',
          style: TextStyle(color: Theme.of(context).colorScheme.onSurface),
        ),
      ),
    ]);
    expect(
      compareScreen(
        tester,
        digest(const [FrameText('Header', color: 'onSurfaceVariant')]),
      ).colorMismatches,
      ['Header: onSurfaceVariant'],
    );

    await pumpTexts(tester, [
      Builder(
        builder: (context) => Text(
          'Header',
          style: TextStyle(
            color: anthorumColorScheme(Brightness.dark).onSurfaceVariant,
          ),
        ),
      ),
    ], brightness: Brightness.dark);
    expect(
      compareScreen(
        tester,
        digest(const [FrameText('Header', color: 'onSurfaceVariant')]),
        brightness: Brightness.dark,
      ).ok,
      isTrue,
    );
  });

  testWidgets(
    'known drift skips all checks and is recorded even when present',
    (tester) async {
      await pumpTexts(tester, const [Text('Team B')]);
      final result = compareScreen(
        tester,
        digest(const [
          FrameText('Team B', style: 'labelSmall', color: 'onSurfaceVariant'),
        ]),
        knownDrift: const {'Team B'},
      );
      expect(result.ok, isTrue);
      expect(result.driftUsed, ['Team B']);
    },
  );

  testWidgets('requires repeated frame text to match repeated screen text', (
    tester,
  ) async {
    await pumpTexts(tester, const [Text('A')]);
    expect(
      compareScreen(
        tester,
        digest(const [FrameText('A'), FrameText('A')]),
      ).missing,
      ['A'],
    );
  });

  testWidgets('an empty digest is ok', (tester) async {
    await pumpTexts(tester, const [Text('anything')]);
    expect(compareScreen(tester, digest(const [])).ok, isTrue);
  });

  testWidgets('rejects unknown palette names', (tester) async {
    await pumpTexts(tester, const [Text('Header')]);
    expect(
      () => compareScreen(
        tester,
        digest(const [FrameText('Header', color: 'nonsense')]),
      ),
      throwsArgumentError,
    );
  });
}

void _ignoreSelection(bool selected) {}
