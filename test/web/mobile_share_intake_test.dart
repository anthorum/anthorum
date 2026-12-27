// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';

import '../support/memory_vault.dart';
import '../support/notifications.dart';
import '../support/settle.dart';

Future<void> _emptyStartup() async {}

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  testWidgets(
    'share sheet follows content type and dismissal consumes the queue',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('anthorum_share_');
      addTearDown(() => root.deleteSync(recursive: true));
      const channel = MethodChannel('org.anthorum.app/share');
      final messenger = tester.binding.defaultBinaryMessenger;
      Map<String, String>? pending;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'getPendingShare');
        final next = pending;
        pending = null;
        return next;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
      );
      await tester.pumpAndSettle();
      final dynamic home = tester.state(find.byType(HomeScreen));
      home.workspace.vault = Vault.withStorage(LocalVaultStorage(root));
      home.workspace.index = const VaultIndex(
        notesByPath: {},
        backlinksByTarget: {},
      );

      for (final scenario in [
        ({'text': 'A plain note'}, 'Add to today', AppIcons.today),
        (
          {'text': 'https://example.org/page'},
          'Save as article',
          Icons.article_outlined,
        ),
        (
          {
            'path': '/cache/photo.png',
            'name': 'photo.png',
            'mime': 'image/png',
            'text': 'https://example.org',
          },
          'Attach to today',
          Icons.image_outlined,
        ),
        (
          {
            'path': '/cache/voice.m4a',
            'name': 'voice.m4a',
            'mime': 'audio/mp4',
          },
          'Save as recording',
          Icons.audiotrack,
        ),
        (
          {
            'path': '/cache/file.pdf',
            'name': 'file.pdf',
            'mime': 'application/pdf',
          },
          'Attach to today',
          Icons.attach_file,
        ),
      ]) {
        pending = scenario.$1;
        // Exercise the native-to-Dart notification, including the real queue loop.
        final delivered = messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('shareAvailable'),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
        final sheet = find.byType(BottomSheet);
        expect(sheet, findsOneWidget);
        expect(
          find.descendant(of: sheet, matching: find.text(scenario.$2)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: sheet, matching: find.byIcon(scenario.$3)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: sheet, matching: find.text('Default')),
          findsOneWidget,
        );
        final fileName = scenario.$1['name'];
        if (fileName != null) {
          expect(find.text(fileName), findsOneWidget);
          expect(find.text('Save as article'), findsNothing);
          expect(find.text('Add link to today'), findsNothing);
        } else if (scenario.$2 == 'Save as article') {
          expect(
            find.text('Fetch and convert the page to text'),
            findsOneWidget,
          );
          expect(find.text('Add link to today'), findsOneWidget);
        } else {
          expect(find.text('Save as article'), findsNothing);
        }
        Navigator.of(tester.element(sheet)).pop();
        await tester.pumpAndSettle();
        await delivered;
        expect(pending, isNull);
        expect(find.byType(BottomSheet), findsNothing);
      }
      expect(root.listSync(), isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a shared recording that was not saved stays the shared one', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('anthorum_share_');
    addTearDown(() => root.deleteSync(recursive: true));
    const channel = MethodChannel('org.anthorum.app/share');
    final messenger = tester.binding.defaultBinaryMessenger;
    final asked = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      // The phone takes the next question as the answer to the share before,
      // unless it was told to keep that one.
      asked.add(call.method);
      return asked.length == 1
          ? {
              'path': '${root.path}/gone.m4a',
              'name': 'a.m4a',
              'mime': 'audio/mp4',
            }
          : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(LocalVaultStorage(root));
    home.workspace.index = const VaultIndex(
      notesByPath: {},
      backlinksByTarget: {},
    );
    messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('shareAvailable'),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save as recording'));
    for (var i = 0; i < 40 && find.text('Try again').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Try again'), findsOneWidget);
    expect(asked, ['getPendingShare', 'keepShare', 'getPendingShare']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a share file that could not be opened is kept until it is', (
    tester,
  ) async {
    const channel = MethodChannel('org.anthorum.app/share');
    final messenger = tester.binding.defaultBinaryMessenger;
    final storage = MemoryVault();
    final file = (await tester.runAsync(() async {
      final root = Directory.systemTemp.createTempSync('anthorum_share_');
      addTearDown(() => root.deleteSync(recursive: true));
      final space = MemoryVault();
      final record = ShareSpaceRecord(
        id: 'thesis',
        name: 'Thesis',
        owner: 'Ana',
        ownerId: await ensureShareOwnerId(storage),
        version: 1,
        builtAt: '2026-12-15T10:00:00.000Z',
        files: const {},
      );
      await space.writeText(shareSpaceRecordPath, jsonEncode(record.toJson()));
      await space.writeText(
        reviewNotePath('chapter-01', inShare: true),
        renderReviewNote(
          target: 'chapter-01',
          targetTitle: 'Introduction',
          annotations: const [],
        ),
      );
      final package = await buildReviewPackage(
        space,
        reviewer: 'Ben',
        reviewerId: 'ben',
        builtAt: DateTime.utc(2026, 12, 16),
      );
      return File('${root.path}/r.anthorumreview')
        ..writeAsBytesSync(package.zip);
    }))!;
    final asked = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      asked.add([call.method, ?call.arguments].join(' '));
      return asked.length == 1
          // What is in it decides, once its name says that it is a share.
          ? {'path': file.path, 'name': 'r.anthorumshare'}
          : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(storage);
    home.workspace.index = const VaultIndex(
      notesByPath: {},
      backlinksByTarget: {},
    );
    home.vaultRegistry = VaultRegistry(
      File('unused-vaults.json'),
      [],
      '',
      deviceId: 'dev1',
    );
    storage.failNotes = true;
    unawaited(
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('shareAvailable'),
        ),
        (_) {},
      ),
    );
    const frame = Duration(milliseconds: 50);
    final again = find.text('Try again');
    await settleUntil(tester, () => again.evaluate().isNotEmpty, pump: frame);
    await tester.pump(const Duration(seconds: 1));
    expect(asked, ['getPendingShare', 'keepShare share-0', 'getPendingShare']);

    storage.failNotes = false;
    await tester.tap(again);
    await settleUntil(tester, () => asked.length > 3, pump: frame);
    expect(asked.last, 'shareSaved share-0');
    expect(asked, hasLength(4));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
