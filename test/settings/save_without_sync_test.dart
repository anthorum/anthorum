import 'dart:io';

import 'package:anthorum/ai/ai_settings.dart';
import 'package:anthorum/audio/processing_policy.dart';
import 'package:anthorum/widgets/nextcloud_connect_dialog.dart';
import 'package:anthorum/widgets/settings_sheet.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/journal_vault.dart';
import '../support/main_places.dart';

void main() {
  testWidgets('without a server a saved setting does not ask for one', (
    tester,
  ) async {
    // With a stored token the settings don't start `gh` to ask for one.
    FlutterSecureStorage.setMockInitialValues({'github_token': 'test-token'});
    final (_, storage) = await openJournal(
      tester,
      size: const Size(800, 1400),
      days: {},
    );
    await tester.tap(mainPlace('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Settings'));
    await tester.pumpAndSettle();
    final settings = tester.widget<SettingsSheet>(find.byType(SettingsSheet));

    Future<void> quiet(String name, Future<void> Function() save) async {
      await tester.runAsync(save);
      // The sync starts by itself after the save: give it time to ask.
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.byType(NextcloudConnectDialog), findsNothing, reason: name);
    }

    await quiet('AI', () => settings.writeAi!(const AiSettings()));
    await quiet('audio', () => settings.audioPolicyWrite!(const AudioPolicy()));
    await quiet('audio now', settings.onProcessAudio!);
    if (!Platform.isMacOS) {
      await quiet(
        'screenshots',
        () => settings.onConfigureScreenshots!('off', '03:00'),
      );
      await quiet('screenshots now', settings.onProcessScreenshots!);
    }
    expect(await storage.exists('_system/settings/ai.json'), isTrue);

    await tester.pumpWidget(const SizedBox());
  });
}
