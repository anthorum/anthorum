import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/sync_notices.dart';
import 'package:anthorum/widgets/background_sync_notice.dart';
import 'package:anthorum_ui/ds/constants.dart';

import '../design/support/frame_digest.dart';
import '../design/support/screen_compare.dart';

/// Sync status for people (SN.1): the app-wide activity the tray and the
/// Android notification read, the desktop notices, and the one-time Android
/// battery prompt against its FigCraft frame.
void main() {
  group('SyncNotices', () {
    late DateTime now;
    late SyncNotices notices;
    setUp(() {
      now = DateTime.utc(2026, 12, 15, 16);
      notices = SyncNotices(now: () => now);
    });

    test('received changes notify once per quiet period, then add up', () {
      final first = notices.noticeFor(
        vaultId: 'a',
        vault: 'Archive',
        source: 'P30',
        received: 3,
      );
      expect(first?.title, 'Archive');
      expect(first?.body, '3 changes arrived from P30');
      now = now.add(const Duration(minutes: 2));
      expect(
        notices.noticeFor(vaultId: 'a', vault: 'Archive', received: 2),
        isNull,
      );
      now = now.add(SyncNotices.quiet);
      expect(
        notices.noticeFor(vaultId: 'a', vault: 'Archive', received: 1)?.body,
        '3 changes arrived',
      );
    });

    test('nothing received, nothing shown', () {
      expect(notices.noticeFor(vaultId: 'a', vault: 'Archive'), isNull);
    });

    test('an error shows once until it changes or a sync succeeds', () {
      expect(
        notices
            .noticeFor(vaultId: 'a', vault: 'Journal', error: 'Signed out')
            ?.title,
        'Sync failed: Journal',
      );
      expect(
        notices.noticeFor(vaultId: 'a', vault: 'Journal', error: 'Signed out'),
        isNull,
      );
      notices.noticeFor(vaultId: 'a', vault: 'Journal');
      expect(
        notices.noticeFor(vaultId: 'a', vault: 'Journal', error: 'Signed out'),
        isNotNull,
      );
    });

    test('a big sync that waits is said once, and again after an answer', () {
      ({int id, String title, String body})? waits() =>
          notices.noticeFor(vaultId: 'a', vault: 'Archive', waits: true);
      expect(waits()!.title, 'Archive: a big sync waits for you');
      expect(waits(), isNull);
      // Another device synced; the list still waits.
      notices.noticeFor(vaultId: 'a', vault: 'Archive', stillWaits: true);
      expect(waits(), isNull);
      notices.noticeFor(vaultId: 'a', vault: 'Archive');
      expect(waits(), isNotNull);
    });

    test('conflicts ask for a choice', () {
      expect(
        notices.noticeFor(vaultId: 'a', vault: 'Journal', conflicts: 2)?.title,
        'Journal: 2 conflicts',
      );
    });
  });

  test('SyncActivity follows the busiest vault and keeps errors', () {
    final activity = SyncActivity();
    activity.progress('Archive', 'Syncing 40/113');
    expect(activity.value.summary, 'Archive · Syncing 40/113');
    activity.progress('Journal', 'Checking local pages');
    activity.finished('Journal', error: 'Signed out');
    expect(activity.value.vault, 'Archive');
    expect(activity.value.busy, isTrue);
    activity.finished('Archive');
    expect(activity.value.busy, isFalse);
    expect(activity.value.summary, 'Sync needs attention: Signed out');
  });

  test('a big file of a paired device keeps its vault syncing', () {
    final activity = SyncActivity();
    activity.progress('Journal', 'Syncing 1/2');
    activity.finished('Journal', error: 'Signed out');
    activity.bigFile('Journal', moving: true);
    expect(activity.value.running.keys, ['Journal']);
    // This device's own sync of the vault ends in between.
    activity.progress('Journal', 'Syncing 2/2');
    expect(activity.value.label, 'Syncing 2/2');
    activity.finished('Journal', error: 'Signed out');
    expect(activity.value.busy, isTrue);
    activity.bigFile('Journal', moving: false);
    expect(activity.value.busy, isFalse);
    expect(activity.value.failed, {'Journal': 'Signed out'});
  });

  for (final brightness in Brightness.values) {
    testWidgets('keep_syncing_dialog ${brightness.name} frame', (tester) async {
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
      final answer = showDialog<bool>(
        context: page,
        builder: (_) => const KeepSyncingDialog(manufacturer: 'huawei'),
      );
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/keep_syncing_dialog_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final result = compareScreen(
        tester,
        frameDigest(spec),
        brightness: brightness,
        unordered: const {'Not now'},
      );
      expect(result.ok, isTrue, reason: result.toString());
      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      expect(await answer, isTrue);
    });
  }

  testWidgets('other makers get no Huawei steps', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: KeepSyncingDialog(manufacturer: 'samsung')),
    );
    expect(find.textContaining('Huawei'), findsNothing);
  });
}
