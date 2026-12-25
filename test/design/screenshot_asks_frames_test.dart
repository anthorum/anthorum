// frames: screenshots_send_dialog, screenshots_scripts_dialog
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/screenshot_asks.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// What a computer asks before it sends screenshots or runs scripts
/// (lib/widgets/screenshot_asks.dart) against the FigCraft frames.
void main() {
  final asks = <String, Future<bool?> Function(BuildContext)>{
    'screenshots_send_dialog': (c) => askSendScreenshots(c, sentBefore: true),
    'screenshots_scripts_dialog': (c) =>
        askRunScreenshotScripts(c, '/home/ana/Screenshots'),
  };
  for (final MapEntry(key: frame, value: ask) in asks.entries) {
    for (final brightness in Brightness.values) {
      testWidgets('$frame ${brightness.name} frame', (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: anthorumTheme(brightness),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => ask(context),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        final spec =
            (jsonDecode(
                      File(
                        'design/figcraft/specs/${frame}_${brightness.name}.json',
                      ).readAsStringSync(),
                    )
                    as Map)
                .cast<String, Object?>();
        final result = compareScreen(
          tester,
          frameDigest(spec),
          brightness: brightness,
          unordered: const {"Don't send", "Don't run"},
        );
        expect(result.ok, isTrue, reason: result.toString());
      });
    }
  }
}
