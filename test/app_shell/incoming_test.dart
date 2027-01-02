// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';

import 'package:anthorum/enrich_support.dart' show repairOutdatedText;
import 'package:anthorum/knowledge_screen.dart';
import 'package:anthorum/widgets/sync_conflict_dialog.dart';
import 'package:anthorum_core/anthorum_core.dart' show emptyDailyTemplate;
import 'package:anthorum_core/models.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/incoming_screen.dart';
import '../support/incoming_vault.dart';
import '../support/journal_vault.dart';
import '../support/main_places.dart';
import '../support/notifications.dart';
import '../support/settle.dart';

/// The one place where the app asks, reports and remembers (SIM.1).
void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  Finder count(String number) =>
      find.descendant(of: find.byType(Badge), matching: find.text(number));

  testWidgets('a waiting repair is two taps away in a new vault', (
    tester,
  ) async {
    final (home, storage) = await openIncomingVault(tester);
    expect(home.workspace.enabledExtensions.value, isEmpty);
    await tester.tap(mainPlace('More'));
    await playFor(tester);
    expect(count('1'), findsOneWidget);
    await tester.tap(find.text('Incoming').last);
    await playFor(tester);
    expect(find.text('Asks you 1'), findsOneWidget);
    expect(find.text('Apply').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Apply'));
    await settleUntil(
      tester,
      () => find.text('Make it a table').evaluate().isEmpty,
      pump: const Duration(milliseconds: 50),
    );
    expect(find.text('Make it a table'), findsNothing);
    expect(
      await storage.readText(dayPath(daysAgo(1))),
      contains('[apples], [2 euros],'),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a repair that no longer fits says so and leaves', (
    tester,
  ) async {
    final (_, storage) = await openIncomingVault(tester);
    await openIncomingFromMore(tester);
    final day = dayPath(daysAgo(1));
    final typed = '${emptyDailyTemplate(day)}No table any more.\n';
    await storage.writeText(day, typed);
    await tester.tap(find.text('Apply'));
    await settleUntil(
      tester,
      () => find.text('Make it a table').evaluate().isEmpty,
      pump: const Duration(milliseconds: 50),
    );
    expect(find.text(repairOutdatedText), findsOneWidget);
    expect(find.text('Make it a table'), findsNothing);
    expect(await storage.readText(day), typed);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a question shows while the days are still looked through', (
    tester,
  ) async {
    final (home, storage) = await openIncomingVault(tester);
    // A day that only the search for repairs reads.
    final old = dayPath(daysAgo(40));
    await storage.writeText(old, 'Long ago.');
    final index = home.workspace.index as VaultIndex;
    home.workspace.index = VaultIndex(
      notesByPath: {
        for (var i = 2; i < 12; i++)
          dayPath(daysAgo(i)): NoteRef(
            id: 'day-$i',
            path: dayPath(daysAgo(i)),
            title: 'Day $i',
            outgoingLinks: const [],
          ),
        ...index.notesByPath,
        old: NoteRef(
          id: 'old-day',
          path: old,
          title: 'Old day',
          outgoingLinks: const [],
        ),
      },
      backlinksByTarget: const {},
    );
    await storage.writeText(
      '_system/enrich/fill/harbour.json',
      jsonEncode({
        'note': 'notes/abc.typ',
        'title': 'Harbour',
        'generated_at': '2026-12-01T10:00:00Z',
        'properties': {'city': 'Lisbon'},
      }),
    );
    final gate = Completer<void>();
    storage
      ..gatedDay = old
      ..readGate = gate.future;
    await tester.tap(mainPlace('More'));
    await playFor(tester);
    await tester.tap(find.text('Incoming').last);
    await playFor(tester);
    expect(find.text('Info for Harbour'), findsOneWidget);
    expect(find.text('Make it a table'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Nothing waits for you'), findsNothing);
    final top = tester.getTopLeft(find.text('Info for Harbour'));

    gate.complete();
    await playFor(tester);
    expect(find.text('Make it a table'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    // What was there did not move away under a finger.
    expect(tester.getTopLeft(find.text('Info for Harbour')), top);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with nothing to ask there is no number', (tester) async {
    await openIncomingVault(tester, repair: false);
    await tester.tap(mainPlace('More'));
    await playFor(tester);
    expect(find.text('Incoming'), findsOneWidget);
    expect(count('0'), findsNothing);
    await tester.tap(find.text('Incoming'));
    await playFor(tester);
    expect(find.text('Asks you'), findsOneWidget);
    expect(find.text('Nothing waits for you'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a reading job that stands still is said, and gone after', (
    tester,
  ) async {
    final (_, storage) = await openIncomingVault(tester, repair: false);
    const status = '_system/screenshots/status.json';
    const why = 'Another run has not ended.';
    await storage.writeText(
      status,
      jsonEncode({
        'skipped_since': DateTime.now()
            .subtract(const Duration(hours: 5))
            .toUtc()
            .toIso8601String(),
        'skipped_why': why,
      }),
    );
    await openIncomingFromMore(tester);
    expect(find.textContaining(why), findsOneWidget);

    // The job reads again and takes the words out.
    await storage.writeText(status, jsonEncode({'processed': 22}));
    await tester.pageBack();
    await playFor(tester);
    await openIncomingFromMore(tester);
    expect(find.textContaining(why), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('every place that left has its words in Incoming', (
    tester,
  ) async {
    await openIncomingVault(tester, all: true);
    await openIncomingFromMore(tester);
    expect(find.text('Asks you 5'), findsOneWidget);
    expect(find.byTooltip('Regroup'), findsOneWidget);
    expect(find.byTooltip('Run suggestions now'), findsOneWidget);
    final asks = await textsOfPart(tester, 'asks');
    for (final (place, texts) in [
      ('Review', ['Repairs', 'Make it a table', 'Apply', 'Reject', 'Later']),
      ('Settings > Problems', ['2 problems', 'Problems']),
      (
        'Settings > Duplicates',
        ['Ana Example', 'AnaExample', 'Keep', 'Merge', 'Not duplicates'],
      ),
      (
        'Settings > Clean up imported pages',
        [
          'Clean up imported pages',
          'Remove empty Logseq drawers and trailing blanks',
        ],
      ),
      ('Processing, failed', ['Processing', 'Heat pump manual', 'Retry']),
      ('Sync', ['1 page has two versions', 'Choose one by one']),
    ]) {
      for (final text in texts) {
        expect(
          asks.any((shown) => shown.contains(text)),
          isTrue,
          reason: '$place: "$text" is not in $asks',
        );
      }
    }
    await showIncomingPart(tester, 'did');
    expect(find.byTooltip('Refresh processing'), findsOneWidget);
    final did = await textsOfPart(tester, 'did');
    for (final text in [
      // Settings > Repairs.
      'Repair pages automatically',
      'Last repair run',
      // More > Processing.
      'Boiler manual',
      'Processing',
    ]) {
      expect(
        did.any((shown) => shown.contains(text)),
        isTrue,
        reason: '"$text" is not in $did',
      );
    }
    await showIncomingPart(tester, 'remembers');
    expect(
      find.byKey(const ValueKey('incoming-scroll-remembers')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  for (final (button, leadsTo) in [
    ('Problems', find.byType(KnowledgeScreen)),
    ('Choose one by one', find.byType(SyncConflictDialog)),
    ('Clean up', find.byType(AlertDialog)),
  ]) {
    testWidgets('$button opens what it did before', (tester) async {
      await openIncomingVault(tester, all: true);
      await openIncomingFromMore(tester);
      final target = find.widgetWithText(FilledButton, button);
      await revealInIncoming(tester, target);
      await tester.tap(target);
      await playFor(tester);
      expect(leadsTo, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Retry sends a failed job again', (tester) async {
    final (_, storage) = await openIncomingVault(tester, all: true);
    await openIncomingFromMore(tester);
    await revealInIncoming(tester, find.text('Retry'));
    await tester.tap(find.text('Retry'));
    await settleUntil(
      tester,
      () => find.text('Asks you 4').evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 50),
    );
    expect(find.text('Heat pump manual'), findsNothing);
    expect(find.text('Asks you 4'), findsOneWidget);
    expect(
      await storage.readText('_system/jobs/articles/a.json'),
      contains('queued'),
    );
    await showIncomingPart(tester, 'did');
    expect(find.text('Heat pump manual'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Settings finds the places that left by their old names', (
    tester,
  ) async {
    await openIncomingVault(tester);
    for (final (words, part) in [
      ('duplicates', 'Asks you'),
      ('problems', 'Asks you'),
      ('repairs', 'Did by itself'),
      ('processing', 'Did by itself'),
      ('learned', 'Remembers'),
    ]) {
      await tester.tap(mainPlace('More'));
      await playFor(tester);
      await tester.tap(find.text('Settings').last);
      await playFor(tester);
      await tester.enterText(find.byType(TextField).last, words);
      await playFor(tester);
      final row = find.text('Incoming › $part');
      expect(row, findsWidgets, reason: words);
      await tester.tap(row.first);
      await playFor(tester);
      expect(incomingTitle(), findsOneWidget, reason: words);
      expect(
        find.descendant(
          of: find.byType(FilledButton),
          matching: find.textContaining(part),
        ),
        findsOneWidget,
        reason: words,
      );
      while (find.byType(BackButton).hitTestable().evaluate().isNotEmpty) {
        await tester.pageBack();
        await playFor(tester);
      }
    }
    await tester.pumpWidget(const SizedBox());
  });
}
