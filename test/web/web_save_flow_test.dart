// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/article_jobs.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/notifications.dart';
import '../support/temp_dir.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  // In a widget test every web request is answered 400, a page that can't
  // be had: the link must survive that.
  for (final on in [true, false]) {
    testWidgets('the first shared page, Save from the web '
        '${on ? 'never switched' : 'switched off'}', (tester) async {
      final root = Directory.systemTemp.createTempSync('anthorum_web_');
      addTearDown(() => deleteTempDir(root));
      const channel = MethodChannel('org.anthorum.app/share');
      final messenger = tester.binding.defaultBinaryMessenger;
      Map<String, String>? pending = {
        'text': 'https://example.org/moss',
        'title': 'Moss',
      };
      messenger.setMockMethodCallHandler(channel, (call) async {
        final next = pending;
        pending = null;
        return next;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(startup: () async {})),
      );
      await tester.pumpAndSettle();
      final dynamic home = tester.state(find.byType(HomeScreen));
      final storage = LocalVaultStorage(root);
      home.vaultRegistry = VaultRegistry(
        File('${root.path}/unused-vaults.json'),
        [],
        '',
        deviceId: 'phone-a',
      );
      home.workspace.vault = Vault.withStorage(storage);
      home.workspace.index = const VaultIndex(
        notesByPath: {},
        backlinksByTarget: {},
      );
      if (!on) {
        await tester.runAsync(
          () async => home.workspace.setExtensionEnabled('web', false),
        );
      }
      expect(home.workspace.enabledExtensions.value, isEmpty);
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('shareAvailable'),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save as article'));

      final file = File(
        '${root.path}/${SharedArticle.parse('https://example.org/moss')!.path}',
      );
      final kept = find.text('Only the link was kept: the site answered 400');
      for (var i = 0; i < 200; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        // Switched off, nothing is fetched: the last thing to come is Articles.
        if (on
            ? kept.evaluate().isNotEmpty
            : i > 20 && home.workspace.enabledExtensions.value.isNotEmpty) {
          break;
        }
      }
      final job = jsonDecode(file.readAsStringSync()) as Map;
      expect(job['status'], 'queued');
      expect(job['url'], 'https://example.org/moss');
      // Given back to the article worker, or never taken from it.
      expect(job, isNot(contains('device')));
      expect(job['app_error'], on ? 'the site answered 400' : null);
      expect(kept, on ? findsOneWidget : findsNothing);
      // The first link brings Articles, and Save from the web unless it was
      // switched off by hand.
      expect(home.workspace.enabledExtensions.value, {
        'research',
        if (on) 'web',
      });
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpWidget(const SizedBox());
    });
  }
}
