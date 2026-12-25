import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/slm_card.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

const _person = ClassReadiness(
  kind: 'person',
  pages: 22,
  accepts: 101,
  rejects: 3,
  entities: 21,
);

Widget _queue(Brightness brightness, ClassReadiness readiness) => MaterialApp(
  theme: anthorumTheme(brightness),
  home: Scaffold(
    appBar: AppBar(title: const Text('Review')),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SlmCard(
                    key: const ValueKey('slm-card-person'),
                    readiness: readiness,
                    onAnswer: (_) {},
                  ),
                  const SizedBox(height: 16),
                  Builder(
                    builder: (context) => Text(
                      'Other classes appear here when they have enough decisions.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: 2,
      destinations: const [
        NavigationDestination(icon: Icon(Icons.today), label: 'Today'),
        NavigationDestination(icon: Icon(Icons.search), label: 'Search'),
        NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
      ],
    ),
  ),
);

void main() {
  testWidgets('person card content and answer actions', (tester) async {
    final answers = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: SlmCard(
            key: const ValueKey('slm-card-person'),
            readiness: _person,
            onAnswer: answers.add,
          ),
        ),
      ),
    );

    expect(find.text('People are ready for a small model'), findsOneWidget);
    expect(find.byKey(const ValueKey('slm-card-person')), findsOneWidget);
    expect(
      find.text('Based on 104 decisions about 21 people; 3 were rejections.'),
      findsOneWidget,
    );
    for (final entry in [
      ('slm-accept', 'Mark as ready', 'accepted'),
      ('slm-later', 'Not now', 'seen'),
      ('slm-no', 'No', 'rejected'),
    ]) {
      final button = find.byKey(ValueKey(entry.$1));
      expect(
        find.descendant(of: button, matching: find.text(entry.$2)),
        findsOneWidget,
      );
      expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
      await tester.tap(button);
      expect(answers.last, entry.$3);
    }
  });

  testWidgets('title uses the plural kind label', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(Brightness.light),
        home: Scaffold(
          body: SlmCard(
            readiness: const ClassReadiness(
              kind: 'place',
              pages: 22,
              accepts: 101,
              rejects: 3,
              entities: 21,
            ),
            onAnswer: (_) {},
          ),
        ),
      ),
    );
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Text && (widget.data ?? '').startsWith('Places'),
      ),
      findsOneWidget,
    );
    expect(pluralLabelForKind('place'), 'Places');
  });

  for (final brightness in Brightness.values) {
    testWidgets('review_slm_card ${brightness.name} frame', (tester) async {
      final mode = brightness.name;
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/review_slm_card_$mode.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_queue(brightness, _person));
      await tester.pumpAndSettle();
      final screens =
          jsonDecode(File('design/screens.json').readAsStringSync()) as Map;
      final drift =
          (((screens['frames'] as Map)['review_slm_card'] as Map)['knownDrift']
                      as List? ??
                  const [])
              .cast<String>()
              .toSet();
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
        knownDrift: drift,
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}
