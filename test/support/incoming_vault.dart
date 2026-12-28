import 'dart:convert';

import 'package:anthorum/nextcloud_sync.dart' show SyncConflict;
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'incoming_screen.dart';
import 'journal_vault.dart';
import 'main_places.dart';
import 'settle.dart';

const _header = '#import "/_system/anthorum.typ" as anthorum\n\n';

/// The whole app over a new vault, with all extensions off, in which one
/// repair waits: a table as typed in another app, in the page of yesterday.
/// With [all] there is one question of each place that Incoming replaced.
Future<(dynamic, MemoryVaultStorage)> openIncomingVault(
  WidgetTester tester, {
  bool repair = true,
  bool problems = false,
  bool all = false,
  ThemeData? theme,
  Size size = const Size(360, 800),
}) async {
  final (dynamic home, storage) = await openJournal(
    tester,
    size: size,
    days: {
      0: 'A quiet day.',
      if (repair)
        1:
            '${emptyDailyTemplate(dayPath(daysAgo(1)))}'
            '| apples | 2 euros |\n| pears | 3 euros |\n',
    },
    theme: theme,
  );
  Future<void> page(String id, String title, String body) => storage.writeText(
    'notes/$id.typ',
    '$_header#show: anthorum.note.with(id: "$id", title: "$title")\n\n$body\n',
  );
  await page('abc', 'Harbour', 'By the sea.');
  if (all) {
    await storage.writeText(
      healLastRunPath,
      jsonEncode({
        'at': DateTime.now().toIso8601String(),
        'completed_at': DateTime.now().toIso8601String(),
        'found': 1,
        'applied': 0,
        'undone': 0,
      }),
    );
    await page('old', 'Old page', ':LOGBOOK:\n:END:\n\nText.');
    await page('ana', 'Ana Example', 'One.');
    await page('ana-2', 'AnaExample', 'Two.');
    await storage.createDirectory('_system/jobs');
    await storage.createDirectory('_system/jobs/articles');
    for (final (name, status) in [('a', 'failed'), ('b', 'processing')]) {
      await storage.writeText(
        '_system/jobs/articles/$name.json',
        jsonEncode({
          'title': name == 'a' ? 'Heat pump manual' : 'Boiler manual',
          'status': status,
          'requested_at': DateTime.now().toIso8601String(),
        }),
      );
    }
  }
  final scanned = (await tester.runAsync(() => scanVaultStorage(storage)))!;
  home.workspace.deviceId = 'phone-1';
  home.workspace.index = VaultIndex(
    notesByPath: {
      ...scanned.notesByPath,
      if (all)
        'notes/old.typ': const NoteRef(
          id: 'old',
          path: 'notes/old.typ',
          title: 'Old page',
          outgoingLinks: [],
          properties: {'import_sha256': 'a1'},
        ),
    },
    backlinksByTarget: scanned.backlinksByTarget,
    problems: [
      if (all || problems)
        for (final id in ['abc', 'other'])
          PkmsProblem(
            code: 'unresolved-link',
            severity: PkmsSeverity.warning,
            subject: 'notes/$id.typ',
            message: 'A link leads nowhere',
          ),
    ],
  );
  if (all || problems) {
    home.workspace.syncConflicts = [
      SyncConflict(
        id: 'c',
        path: 'notes/abc.typ',
        recordPath: '.anthorum/conflicts/c.json',
        createdAt: DateTime(2026, 12, 10, 12),
        localExists: true,
        remoteExists: true,
      ),
    ];
  }
  home.workspace.notifyListeners();
  await tester.pump();
  return (home, storage);
}

/// More, then Incoming: the two taps to the questions.
Future<void> openIncomingFromMore(WidgetTester tester) async {
  await tester.tap(mainPlace('More'));
  await playFor(tester);
  await tester.tap(find.text('Incoming').last);
  await playFor(tester);
  await settleUntil(
    tester,
    () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
    pump: const Duration(milliseconds: 50),
  );
  expect(incomingTitle(), findsOneWidget);
  // A message at the bottom would lie over the last row.
  ScaffoldMessenger.of(tester.element(incomingTitle())).clearSnackBars();
  await playFor(tester);
}

/// Shows another part of Incoming.
Future<void> showIncomingPart(WidgetTester tester, String part) async {
  await tester.tap(find.byKey(ValueKey('incoming-$part')));
  await playFor(tester);
}

/// Lets files and animations go on for a moment.
Future<void> playFor(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Every text on the list of the part [part], from its top to its end.
Future<Set<String>> textsOfPart(WidgetTester tester, String part) async {
  final list = find.byKey(ValueKey('incoming-scroll-$part'));
  final position = tester
      .state<ScrollableState>(
        find.descendant(of: list, matching: find.byType(Scrollable)).first,
      )
      .position;
  final texts = <String>{};
  for (var at = 0.0; ; at += 200) {
    position.jumpTo(at.clamp(0, position.maxScrollExtent));
    await tester.pump();
    for (final text in tester.widgetList<Text>(
      find.descendant(of: list, matching: find.byType(Text)),
    )) {
      texts.add(text.data ?? text.textSpan!.toPlainText());
    }
    if (at >= position.maxScrollExtent) return texts;
  }
}
