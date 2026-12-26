import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/journal_vault.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

void main() {
  for (final choice in ['Save as recording', 'Attach to today']) {
    testWidgets('$choice: the page of the recording says which app sent it', (
      tester,
    ) async {
      final folder = Directory.systemTemp.createTempSync('shared-recording-');
      addTearDown(() => deleteTempDir(folder));
      final file = File('${folder.path}/voice.m4a')
        ..writeAsBytesSync([1, 2, 3]);
      const channel = MethodChannel('org.anthorum.app/share');
      final messenger = tester.binding.defaultBinaryMessenger;
      final (_, storage) = await openJournal(tester, days: {});
      Map<String, String>? pending = {
        'path': file.path,
        'name': 'voice.m4a',
        'mime': 'audio/mp4',
        'referrer': 'org.telegram.messenger',
      };
      messenger.setMockMethodCallHandler(channel, (call) async {
        final next = pending;
        pending = null;
        return next;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      unawaited(
        messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('shareAvailable'),
          ),
          (_) {},
        ),
      );
      final button = find.text(choice);
      await settleUntil(
        tester,
        () => button.evaluate().isNotEmpty,
        pump: const Duration(milliseconds: 50),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(button);

      String? page;
      Future<bool> written() async {
        for (final entry in await storage.list(path: 'notes')) {
          final text = await storage.readText(entry.path);
          if (text.contains('kind: "audio"')) page = text;
        }
        return page != null;
      }

      await settleUntilAsync(
        tester,
        written,
        pump: const Duration(milliseconds: 50),
      );
      expect(page, contains('"source_app": "Telegram"'));
      await tester.pumpWidget(const SizedBox());
    });
  }
}
