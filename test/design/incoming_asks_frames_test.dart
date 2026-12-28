// frames: incoming_asks, incoming_day_choice
//
// "Asks you" of Incoming in the whole app over a made-up vault. With
// RENDER_DIR set it also saves PNGs with real fonts.
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/screenshot_events.dart' show kEventFoundOn;
import 'package:anthorum/widgets/incoming/incoming_screen.dart';
import 'package:anthorum/widgets/screenshot_strip.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/date_format.dart' show isoDay;
import 'package:anthorum_ui/ds/constants.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/incoming_vault.dart';
import '../support/journal_vault.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

void main() {
  void expectFrame(
    WidgetTester tester,
    String frame,
    Brightness brightness, {
    Map<String, String> madeUp = const {},
  }) {
    var spec = File(
      'design/figcraft/specs/${frame}_${brightness.name}.json',
    ).readAsStringSync();
    for (final MapEntry(:key, :value) in madeUp.entries) {
      expect(spec, contains(key));
      spec = spec.replaceAll(key, value);
    }
    final digest = frameDigest(
      (jsonDecode(spec) as Map).cast<String, Object?>(),
    );
    // In the app Incoming lies over the Journal.
    if (madeUp.isNotEmpty) {
      digest.overlayTexts.addAll(digest.texts);
      digest.texts.clear();
    }
    final result = compareScreen(tester, digest, brightness: brightness);
    expect(result.ok, isTrue, reason: '$frame ${brightness.name}: $result');
  }

  for (final brightness in Brightness.values) {
    testWidgets('incoming_asks ${brightness.name} frame', (tester) async {
      await openIncomingVault(
        tester,
        problems: true,
        theme: anthorumTheme(brightness),
        size: const Size(360, 1200),
      );
      await openIncomingFromMore(tester);
      String line(String start) =>
          tester.widgetList<Text>(find.textContaining(start)).first.data!;
      expect(line('Before: '), contains('| apples | 2 euros |'));
      expectFrame(
        tester,
        'incoming_asks',
        brightness,
        madeUp: {
          'in 2026-12-04': 'in ${dayPath(daysAgo(1)).split('/').last}'
              .replaceAll('.typ', ''),
          // The frame shows the changed line only.
          'Before: | apples | 2 euros |': jsonEncode(
            line('Before: '),
          ).replaceAll(RegExp(r'^"|"$'), ''),
          'After: [apples], [2 euros],': jsonEncode(
            line('After: '),
          ).replaceAll(RegExp(r'^"|"$'), ''),
        },
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('incoming_day_choice ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final waiting = ValueNotifier(1);
      addTearDown(waiting.dispose);
      String? answer;
      final today = isoDay(DateTime.now());
      final event = NoteRef(
        id: 'dinner',
        path: 'events/dinner.typ',
        title: 'Dinner with Ines',
        kind: 'event',
        date: '${DateTime.now().year}-12-04',
        outgoingLinks: const [],
        properties: {
          kEventFoundOn: today,
          'attention': 'new',
          'start': '20:30',
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: IncomingScreen(
            waiting: waiting,
            actions: (_, _) => const [],
            part: (_, _) => SliverToBoxAdapter(
              child: ScreenshotStrip(
                index: VaultIndex(
                  notesByPath: {event.path: event},
                  backlinksByTarget: const {},
                ),
                day: today,
                onOpenPath: (_) {},
                imageResolver: (_) async => null,
                incoming: true,
                onDecide: (note, action) async => answer = action,
              ),
            ),
          ),
        ),
      );
      await tester.longPress(find.text('Dinner with Ines'));
      await tester.pumpAndSettle();
      expectFrame(tester, 'incoming_day_choice', brightness);
      await tester.tap(find.text('Remove from calendar'));
      await tester.pumpAndSettle();
      expect(answer, 'removed');
    });
  }
}
