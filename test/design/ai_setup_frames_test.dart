// frame: ai_setup_share_sheet
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/ai_setup_share_sheet.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/ds/app_sheet.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// Settings > AI > Share as setup against its FigCraft frame (decision 0059).
void main() {
  Future<void> open(
    WidgetTester tester,
    Brightness brightness,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        theme: anthorumTheme(brightness),
        home: Builder(
          builder: (context) {
            page = context;
            return const Scaffold();
          },
        ),
      ),
    );
    unawaited(
      showAppSheet<AiSetupChoice>(
        page,
        isScrollControlled: true,
        builder: (_) => const AiSetupShareSheet(
          initialName: "Screenshots on Andre's PC",
          servers: [('pc', 'Studio PC', 'desktop-pc')],
          tasks: ['screenshots', 'transcribe'],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final brightness in Brightness.values) {
    testWidgets('ai_setup_share_sheet ${brightness.name} frame', (
      tester,
    ) async {
      await open(tester, brightness);
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/ai_setup_share_sheet_${brightness.name}.json',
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

  testWidgets('Share returns the ticked servers and tasks', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AiSetupChoice? choice;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => choice = await showAppSheet<AiSetupChoice>(
                context,
                isScrollControlled: true,
                builder: (_) => const AiSetupShareSheet(
                  servers: [('pc', 'Studio PC', 'desktop-pc')],
                  tasks: ['screenshots', 'transcribe'],
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Transcription'));
    await tester.pump();
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(choice?.name, 'My AI setup');
    expect(choice?.connections, {'pc'});
    expect(choice?.tasks, {'screenshots'});
  });
}
