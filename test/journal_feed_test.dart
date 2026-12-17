// Journal feed windowing tests need a *real* vault opened through the app's
// normal boot path (`VaultRegistry.load()` -> `Vault.ensureCreated()` ->
// `WorkspaceController.openVault()` -> background `rebuildIndex()`), because
// `_JournalFeed` is private to lib/app_mobile.dart and can only be reached by
// driving the full `AnthorumApp()` into journal mode.
//
// That real vault I/O is genuine dart:io work, and the default `flutter test`
// binding (`AutomatedTestWidgetsFlutterBinding`) runs each test inside a
// FakeAsync zone: it advances a *virtual* clock so Timer-based waits can be
// fast-forwarded without a real delay, but a bare dart:io Future (file
// exists/read/write) started from that zone never actually gets driven to
// completion by `pump()`/`pumpAndSettle()` — the test just "settles" with the
// operation forever pending, and the vault silently never finishes opening
// (confirmed empirically while writing this test: `pumpAndSettle()` returns
// without error, but `workspace.index` stays null forever). This file uses
// `LiveTestWidgetsFlutterBinding` instead, which runs on the real clock, so
// the app's own real I/O actually completes. Real I/O also means the vault's
// background index rebuild reaches `TaskScheduler.reconcile()`, which calls
// into `flutter_local_notifications` — a plugin never registered under
// `flutter test` — so a fake `FlutterLocalNotificationsPlatform` is installed
// below purely to keep that unrelated, pre-existing gap from crashing these
// tests (production code is unchanged; this is test-only scaffolding).
// ignore_for_file: depend_on_referenced_packages
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/models.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/journal_feed.dart';
import 'support/read_link.dart';
import 'support/temp_dir.dart';

const _pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

class _CountingIndex extends VaultIndex {
  _CountingIndex(Map<String, NoteRef> notes)
    : super(notesByPath: notes, backlinksByTarget: const {});

  int reads = 0;

  @override
  List<NoteRef> get notes {
    reads++;
    return super.notes;
  }
}

class _CountingTasks extends ListBase<TaskRef> {
  _CountingTasks(this.items);
  final List<TaskRef> items;
  int reads = 0;
  @override
  int get length => items.length;
  @override
  set length(int value) => throw UnsupportedError('immutable');
  @override
  TaskRef operator [](int index) {
    reads++;
    return items[index];
  }

  @override
  void operator []=(int index, TaskRef value) =>
      throw UnsupportedError('immutable');
}

class _FakeNotificationsPlatform extends FlutterLocalNotificationsPlatform
    with MockPlatformInterfaceMixin {
  @override
  Future<void> cancelAll() async {}

  @override
  Future<void> zonedSchedule({
    required int id,
    String? title,
    String? body,
    required dynamic scheduledDate,
    String? payload,
    dynamic matchDateTimeComponents,
  }) async {}
}

/// Points `getApplicationDocumentsDirectory()` at a fresh temp directory,
/// creates a real vault there (via the app's own [Vault] API) with one
/// `daily/...` note per entry in [dailies], and registers it as the active
/// vault so `AnthorumApp()` opens straight into it — the same mechanism
/// `test/vault_registry_test.dart` uses to make path_provider work headless.
/// A non-empty map value is appended after the day's default (heading-only)
/// template so tests can control how tall a given day renders.
Future<Directory> seedJournalVault(
  List<MapEntry<DateTime, String>> dailies,
) async {
  final base = await Directory.systemTemp.createTemp('anthorum_journal_feed_');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        _pathProviderChannel,
        (call) async => call.method == 'getApplicationDocumentsDirectory'
            ? base.path
            : null,
      );
  final vaultDir = Directory('${base.path}/vault');
  final vault = Vault(vaultDir);
  await vault.ensureCreated();
  for (final entry in dailies) {
    final path = await vault.todayNote(entry.key);
    await vault.storage.writeText(
      path,
      '${await vault.readText(path)}\n${entry.value}\n',
    );
  }
  final vaultEntry = VaultEntry(
    id: 'vault',
    name: 'Vault',
    path: vaultDir.path,
  );
  await File('${base.path}/vaults.json').writeAsString(
    jsonEncode({
      'version': 3,
      'active': vaultEntry.id,
      'onboardingComplete': true,
      'vaults': [vaultEntry.toJson()],
    }),
  );
  return base;
}

Future<void> teardownJournalVault(Directory base) async {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_pathProviderChannel, null);
  await base.delete(recursive: true);
}

/// Body long enough that a single day reliably overflows the default test
/// viewport, so the feed becomes scrollable with just that one day loaded.
String longJournalBody() => List.generate(
  60,
  (i) => 'Filler journal line $i padding the day well past viewport height.',
).join('\n\n');

/// The real vault open + background index run on real I/O, which
/// `pumpAndSettle` does not wait for — on slow CI runners the feed is still
/// empty when it settles. Polls the real clock until [finder] matches (the
/// index landing triggers a rebuild that the next pump picks up).
Future<void> pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  if (finder.evaluate().isEmpty) {
    // CI-only diagnosis aid: show what actually rendered instead.
    final texts = find
        .byType(Text)
        .evaluate()
        .map((e) => (e.widget as Text).data ?? '<rich>')
        .toList();
    debugPrint('pumpUntilFound timed out; visible Text widgets: $texts');
  }
}

/// Switches to the journal destination and waits for the feed. The tap can
/// land while the app is still finishing its boot (dirty-save in
/// `_selectDestination` and friends), so it is retried until day cards show.
Future<void> openJournal(WidgetTester tester) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (find.byType(AnthorumReadView).evaluate().isEmpty &&
      DateTime.now().isBefore(deadline)) {
    await tester.tap(find.text('Journal').last, warnIfMissed: false);
    await tester.pumpAndSettle();
    final retryAt = DateTime.now().add(const Duration(seconds: 2));
    while (find.byType(AnthorumReadView).evaluate().isEmpty &&
        DateTime.now().isBefore(retryAt)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }
  await pumpUntilFound(tester, find.byType(AnthorumReadView));
}

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  FlutterLocalNotificationsPlatform.instance = _FakeNotificationsPlatform();

  testWidgets('journal reuses sorted days until the index changes', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp('journal_index_cache_');
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    const path = 'daily/2026-10-08.typ';
    await vault.storage.writeText(path, longJournalBody());
    const note = NoteRef(
      id: '2026-10-08',
      path: path,
      title: '2026-10-08',
      date: '2026-10-08',
      kind: 'daily',
      outgoingLinks: [],
    );
    final first = _CountingIndex({path: note});
    Widget app(VaultIndex index) => MaterialApp(
      home: JournalFeed(vault: vault, index: index, onOpenPath: (_) {}),
    );
    await tester.pumpWidget(app(first));
    await pumpUntilFound(tester, find.byType(AnthorumReadView));
    await tester.pumpWidget(app(first));
    await tester.pump();
    expect(first.reads, 1);

    final second = _CountingIndex({path: note});
    await tester.pumpWidget(app(second));
    await tester.pump();
    expect(second.reads, 1);
    expect(find.text(humanDate(DateTime(2026, 10, 8))), findsOneWidget);
  });

  testWidgets(
    'journal indexes task rows once per index and preserves note identity',
    (tester) async {
      final root = await Directory.systemTemp.createTemp('journal_tasks_');
      addTearDown(() => deleteTempDir(root));
      final vault = Vault(root);
      const path = 'daily/2026-10-08.typ';
      await vault.storage.writeText(
        path,
        '#tylog.task(id: "a", text: "Source A")\n\n#tylog.task(id: "b", text: "Source B")',
      );
      const note = NoteRef(
        id: 'day',
        path: path,
        title: 'Day',
        date: '2026-10-08',
        kind: 'daily',
        outgoingLinks: [],
      );
      final tasks = _CountingTasks(const [
        TaskRef(id: 'a', notePath: 'other.typ', text: 'Wrong note'),
        TaskRef(id: 'a', notePath: path, text: 'Indexed A'),
        TaskRef(id: 'b', notePath: path, text: 'Indexed B'),
      ]);
      final index = VaultIndex(
        notesByPath: const {path: note},
        backlinksByTarget: const {},
        tasks: tasks,
      );
      Widget app(VaultIndex value) => MaterialApp(
        home: JournalFeed(vault: vault, index: value, onOpenPath: (_) {}),
      );
      await tester.pumpWidget(app(index));
      await pumpUntilFound(tester, find.text('Indexed B'));
      expect(find.text('Indexed A'), findsOneWidget);
      expect(find.text('Wrong note'), findsNothing);
      final reads = tasks.reads;
      await tester.pumpWidget(app(index));
      await tester.pump();
      expect(tasks.reads, reads);
      final replacement = VaultIndex(
        notesByPath: const {path: note},
        backlinksByTarget: const {},
        tasks: const [TaskRef(id: 'a', notePath: path, text: 'Updated A')],
      );
      await tester.pumpWidget(app(replacement));
      await tester.pump();
      expect(find.text('Updated A'), findsOneWidget);
      expect(find.text('Source B'), findsOneWidget);
    },
  );

  testWidgets('journal read failure offers Retry and reloads the day', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp('anthorum_journal_retry_');
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    const path = 'daily/2026-10-08.typ';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JournalFeed(
            vault: vault,
            index: const VaultIndex(
              notesByPath: {
                path: NoteRef(
                  id: '2026-10-08',
                  path: path,
                  title: '2026-10-08',
                  date: '2026-10-08',
                  kind: 'daily',
                  outgoingLinks: [],
                ),
              },
              backlinksByTarget: {},
            ),
            onOpenPath: (_) {},
          ),
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('Could not read this day.'));
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await vault.storage.writeText(path, 'Recovered journal prose');
    await tester.tap(find.text('Retry'));
    await pumpUntilFound(tester, find.text('Recovered journal prose'));
    expect(find.text('Could not read this day.'), findsNothing);
    expect(find.text('Recovered journal prose'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('journal reloads a daily when its indexed content changes', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp('journal_invalidate_');
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    const path = 'daily/2026-10-08.typ';
    await vault.storage.writeText(path, 'Original journal prose');
    const firstNote = NoteRef(
      id: 'day',
      path: path,
      title: 'Day',
      date: '2026-10-08',
      kind: 'daily',
      outgoingLinks: [],
      contentHash: 'first',
    );
    Widget app(NoteRef note) => MaterialApp(
      home: JournalFeed(
        vault: vault,
        index: VaultIndex(
          notesByPath: {path: note},
          backlinksByTarget: const {},
        ),
        onOpenPath: (_) {},
      ),
    );
    await tester.pumpWidget(app(firstNote));
    await pumpUntilFound(tester, find.text('Original journal prose'));
    await vault.storage.writeText(path, 'Updated journal prose');
    await tester.pumpWidget(app(firstNote.copyWith(contentHash: 'second')));
    await pumpUntilFound(tester, find.text('Updated journal prose'));
    expect(find.text('Original journal prose'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('journal lists only real pages; a day\'s events stay collapsed', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp('anthorum_journal_events_');
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    final now = DateTime.now();
    final yesterday = isoDay(now.subtract(const Duration(days: 1)));
    final twoDaysAgo = isoDay(now.subtract(const Duration(days: 2)));
    final tomorrow = isoDay(now.add(const Duration(days: 1)));
    final path = 'daily/$yesterday.typ';
    await vault.storage.writeText(path, '= $yesterday\n');
    final opened = <String>[];
    CalendarItem event(String date, String title) => CalendarItem(
      date: date,
      start: '19:00',
      kind: CalendarItemKind.dateRef,
      title: title,
      notePath: 'events/$title.typ',
    );
    Widget app(Key key) => MaterialApp(
      home: Scaffold(
        body: JournalFeed(
          key: key,
          vault: vault,
          index: VaultIndex(
            notesByPath: {
              path: NoteRef(
                id: yesterday,
                path: path,
                title: yesterday,
                kind: 'daily',
                date: yesterday,
                outgoingLinks: const [],
              ),
            },
            backlinksByTarget: const {},
          ),
          events: [
            event(yesterday, 'Yesterday class'),
            event(twoDaysAgo, 'Pageless class'),
            event(tomorrow, 'Tomorrow lab'),
          ],
          onOpenPath: opened.add,
        ),
      ),
    );
    await tester.pumpWidget(app(const ValueKey(1)));
    await tester.pumpAndSettle();
    expect(find.text('Coming up'), findsNothing);
    expect(find.text('Tomorrow lab'), findsNothing);
    expect(find.text(humanDate(DateTime.parse(twoDaysAgo))), findsNothing);
    expect(find.text('Yesterday class'), findsNothing);
    await tester.tap(find.text('Agenda · 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yesterday class'));
    expect(opened, ['events/Yesterday class.typ']);

    // A scroll offset saved in the day's storage slot must not reach the
    // tile: unkeyed, it cast the double to bool and every day went grey.
    final dayGroup = find.byKey(ValueKey('journal-day-$yesterday')).first;
    final dayElement = tester.element(dayGroup);
    PageStorage.of(dayElement).writeState(dayElement, 120.0);
    await tester.pumpWidget(app(const ValueKey(2)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Agenda · 1'), findsOneWidget);
  });

  testWidgets('journal atom tap wins while its background still opens', (
    tester,
  ) async {
    final base = await Directory.systemTemp.createTemp('anthorum_journal_card_');
    addTearDown(() => deleteTempDir(base));
    final vault = Vault(Directory('${base.path}/vault'));
    final day = DateTime(2026, 8, 4);
    final path = await vault.todayNote(day);
    await vault.storage.writeText(path, '#tylog.ref-note("p")[Ann]');
    final opened = <String>[];
    final tapped = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: JournalFeed(
          vault: vault,
          index: VaultIndex(
            notesByPath: {
              path: NoteRef(
                id: '2026-08-04',
                path: path,
                title: '2026-08-04',
                kind: 'daily',
                date: '2026-08-04',
                outgoingLinks: const [],
              ),
            },
            backlinksByTarget: const {},
          ),
          onOpenPath: opened.add,
          onAtomTap: tapped.add,
        ),
      ),
    );
    await pumpUntilFound(
      tester,
      find.textContaining('Ann', findRichText: true),
    );

    await tapReadLink(tester, 'Ann');
    expect(tapped.single, startsWith('#tylog.ref-note("p")'));
    expect(opened, isEmpty);

    await tester.tap(find.text(humanDate(day)));
    expect(opened, [path]);
  });

  testWidgets('journal days are flat groups with an opening title row', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp('journal_flat_days_');
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    const firstPath = 'daily/2026-08-04.typ';
    const secondPath = 'daily/2026-08-03.typ';
    await vault.storage.writeText(firstPath, 'First day');
    await vault.storage.writeText(secondPath, 'Second day');
    final first = NoteRef(
      id: '2026-08-04',
      path: firstPath,
      title: '2026-08-04',
      date: '2026-08-04',
      kind: 'daily',
      outgoingLinks: const [],
    );
    final second = NoteRef(
      id: '2026-08-03',
      path: secondPath,
      title: '2026-08-03',
      date: '2026-08-03',
      kind: 'daily',
      outgoingLinks: const [],
    );
    final opened = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: JournalFeed(
          vault: vault,
          index: VaultIndex(
            notesByPath: {firstPath: first, secondPath: second},
            backlinksByTarget: const {},
          ),
          onOpenPath: opened.add,
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('First day'));

    expect(find.byType(Card), findsNothing);
    // The feed pages: only the days built so far are checked.
    var built = 0;
    for (final day in [first, second]) {
      final group = find.byKey(ValueKey('journal-day-${day.date}'));
      if (group.evaluate().isEmpty) continue;
      built++;
      expect(group, findsOneWidget);
      expect(
        find.descendant(of: group, matching: find.byIcon(Icons.chevron_right)),
        findsOneWidget,
      );
    }
    expect(built, greaterThan(0));
    // One hairline after each day plus the one inside each day (M13 keeps it).
    expect(find.byType(Divider), findsNWidgets(built * 2));

    await tester.tap(find.byKey(const ValueKey('journal-day-2026-08-04')));
    expect(opened, [firstPath]);
  });

  testWidgets('journal table tap opens the day page', (tester) async {
    final base = await Directory.systemTemp.createTemp('anthorum_journal_card_');
    addTearDown(() => deleteTempDir(base));
    final vault = Vault(Directory('${base.path}/vault'));
    final day = DateTime(2026, 8, 4);
    final path = await vault.todayNote(day);
    await vault.storage.writeText(
      path,
      'intro\n\n#table(columns: 2, [*Name*], [*Qty*], [apples], [3])\n\nend',
    );
    final opened = <String>[];
    final tapped = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: JournalFeed(
          vault: vault,
          index: VaultIndex(
            notesByPath: {
              path: NoteRef(
                id: '2026-08-04',
                path: path,
                title: '2026-08-04',
                kind: 'daily',
                date: '2026-08-04',
                outgoingLinks: const [],
              ),
            },
            backlinksByTarget: const {},
          ),
          onOpenPath: opened.add,
          onAtomTap: tapped.add,
        ),
      ),
    );
    await pumpUntilFound(tester, find.byType(Table));

    await tester.tap(find.byType(Table));
    expect(opened, [path]);
    expect(tapped, isEmpty);
  });

  testWidgets('journal feed shows only the newest day at first', (
    tester,
  ) async {
    final now = DateTime.now();
    final days = [for (var i = 0; i < 5; i++) now.subtract(Duration(days: i))];
    final base = await seedJournalVault([
      for (final day in days) MapEntry(day, longJournalBody()),
    ]);
    addTearDown(() => teardownJournalVault(base));

    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await openJournal(tester);

    expect(find.byType(AnthorumReadView), findsOneWidget);
    expect(find.text(humanDate(days[0])), findsOneWidget);
    expect(find.text(humanDate(days[4])), findsNothing);
    // The loader sentinel row exists below the fold but is deliberately NOT
    // asserted here: ListView.builder only builds rows near the viewport, so
    // the sentinel isn't in the tree until the user scrolls toward it —
    // which is exactly the lazy behavior under test.
  });

  // NOTE deliberately absent: a per-trigger "+1 day per scroll" widget test.
  // Under LiveTestWidgetsFlutterBinding the lazy list disposes far rows and
  // relayouts shift the clamped position between pumps, so counting built
  // AnthorumReadViews per trigger is non-deterministic (verified empirically:
  // the window state itself grows exactly once per near-bottom trigger —
  // the extent latch in _JournalFeedState._onScroll — but the built-widget
  // count at assert time depends on viewport geometry). The load-everything
  // regression is pinned by the two tests in this file; one-per-trigger is
  // enforced by the latch and was verified live on device.

  testWidgets(
    'journal feed bootstrap-grows past a viewport-filling tiny today',
    (tester) async {
      final now = DateTime.now();
      final days = [
        for (var i = 0; i < 5; i++) now.subtract(Duration(days: i)),
      ];
      final base = await seedJournalVault([
        MapEntry(days[0], ''), // today: heading only, cannot fill the screen
        for (final day in days.skip(1)) MapEntry(day, longJournalBody()),
      ]);
      addTearDown(() => teardownJournalVault(base));

      await tester.pumpWidget(const AnthorumApp());
      await tester.pumpAndSettle();
      await openJournal(tester);
      expect(find.text('Start writing…'), findsOneWidget);
      // The bootstrap growth needs a second day card; give it the same wait.
      final second = DateTime.now().add(const Duration(seconds: 10));
      int renderedDays() =>
          find.byType(AnthorumReadView).evaluate().length +
          find.text('Start writing…').evaluate().length;
      while (renderedDays() < 2 && DateTime.now().isBefore(second)) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final rendered = renderedDays();
      expect(rendered, greaterThanOrEqualTo(2));
      expect(rendered, lessThan(5));
    },
  );
}
