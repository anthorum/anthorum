// The last tests here need a *real* vault opened through the app's normal boot
// path (`VaultRegistry.load()` -> `Vault.ensureCreated()` ->
// `WorkspaceController.openVault()` -> background `rebuildIndex()`), to see the
// older days load below today's page as the app shows them.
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
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/journal_feed.dart';
import '../support/notifications.dart';
import '../support/read_link.dart';
import '../support/settle.dart';
import '../support/temp_dir.dart';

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

/// Points `getApplicationDocumentsDirectory()` at a fresh temp directory,
/// creates a real vault there (via the app's own [Vault] API) with one
/// `daily/...` note per entry in [dailies], and registers it as the active
/// vault so `AnthorumApp()` opens straight into it — the same mechanism
/// `test/vault/vault_registry_test.dart` uses to make path_provider work headless.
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

/// The first scan ends with the articles it saw, written to `vaults.json`
/// beside the vault. Deleting the folder before that fails the test.
Future<void> settleJournalVault(WidgetTester tester, Directory base) async {
  final registry = File('${base.path}/vaults.json');
  Future<bool> written() async =>
      (await registry.readAsString()).contains('"seenArticles"');
  await settleUntilAsync(tester, written);
  expect(await tester.runAsync(written), isTrue);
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

/// The feed is a sliver under today's page; alone it needs a scroll view.
Widget journal(JournalFeed feed) =>
    Scaffold(body: CustomScrollView(slivers: [feed]));

/// Opens [day] (ISO) in place with its arrow, once its row is there.
Future<void> openDay(WidgetTester tester, String day) async {
  final arrow = find.byKey(ValueKey('journal-arrow-$day'));
  await pumpUntilFound(tester, arrow);
  await tester.tap(arrow);
  await tester.pump();
}

/// The rows of the days before today that are built now.
Finder dayRows() => find.byWidgetPredicate(
  (widget) => switch (widget.key) {
    ValueKey<String>(:final value) => value.startsWith('journal-arrow-'),
    _ => false,
  },
);

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  testWidgets('a journal without earlier days offers Help', (tester) async {
    final root = await Directory.systemTemp.createTemp('journal_new_');
    addTearDown(() => deleteTempDir(root));
    var help = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: journal(
          JournalFeed(
            vault: Vault(root),
            index: _CountingIndex({}),
            onOpenPath: (_) {},
            onHelp: () => help++,
          ),
        ),
      ),
    );
    await tester.tap(find.text('New here? See how it works'));
    expect(help, 1);
  });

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
      home: journal(
        JournalFeed(vault: vault, index: index, onOpenPath: (_) {}),
      ),
    );
    await tester.pumpWidget(app(first));
    await openDay(tester, '2026-10-08');
    await pumpUntilFound(tester, find.byType(AnthorumReadView));
    await tester.pumpWidget(app(first));
    await tester.pump();
    expect(first.reads, 1);

    final second = _CountingIndex({path: note});
    await tester.pumpWidget(app(second));
    await tester.pump();
    expect(second.reads, 1);
    expect(find.text(compactHumanDate(DateTime(2026, 10, 8))), findsOneWidget);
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
        home: journal(
          JournalFeed(vault: vault, index: value, onOpenPath: (_) {}),
        ),
      );
      await tester.pumpWidget(app(index));
      await openDay(tester, '2026-10-08');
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
    final root = await Directory.systemTemp.createTemp(
      'anthorum_journal_retry_',
    );
    addTearDown(() => deleteTempDir(root));
    final vault = Vault(root);
    const path = 'daily/2026-10-08.typ';
    await tester.pumpWidget(
      MaterialApp(
        home: journal(
          JournalFeed(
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
    // The closed row says so too; its Retry is inside.
    await pumpUntilFound(tester, find.text('Could not read this day.'));
    await openDay(tester, '2026-10-08');
    await pumpUntilFound(tester, find.text('Retry'));
    expect(find.text('Could not read this day.'), findsOneWidget);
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
      home: journal(
        JournalFeed(
          vault: vault,
          index: VaultIndex(
            notesByPath: {path: note},
            backlinksByTarget: const {},
          ),
          onOpenPath: (_) {},
        ),
      ),
    );
    await tester.pumpWidget(app(firstNote));
    // The one line of the closed row, then the day itself.
    await pumpUntilFound(tester, find.text('Original journal prose'));
    await openDay(tester, '2026-10-08');
    await pumpUntilFound(tester, find.byType(AnthorumReadView));
    expect(find.text('Original journal prose'), findsOneWidget);
    await vault.storage.writeText(path, 'Updated journal prose');
    await tester.pumpWidget(app(firstNote.copyWith(contentHash: 'second')));
    await pumpUntilFound(tester, find.text('Updated journal prose'));
    expect(find.text('Original journal prose'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('journal lists only real pages; a day\'s events stay collapsed', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp(
      'anthorum_journal_events_',
    );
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
      home: journal(
        JournalFeed(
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
    expect(find.byKey(ValueKey('journal-day-$twoDaysAgo')), findsNothing);
    expect(find.byKey(ValueKey('journal-day-$yesterday')), findsOneWidget);
    expect(find.text('Yesterday class'), findsNothing);
    await openDay(tester, yesterday);
    await tester.pumpAndSettle();
    expect(find.text('Yesterday class'), findsNothing);
    await tester.tap(find.text('Schedule · 1'));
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
    if (find.text('Schedule · 1').evaluate().isEmpty) {
      await openDay(tester, yesterday);
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
    expect(find.text('Schedule · 1'), findsOneWidget);
  });

  testWidgets('journal atom tap wins while its background still opens', (
    tester,
  ) async {
    final base = await Directory.systemTemp.createTemp(
      'anthorum_journal_card_',
    );
    addTearDown(() => deleteTempDir(base));
    final vault = Vault(Directory('${base.path}/vault'));
    final day = DateTime(2026, 8, 4);
    final path = await vault.todayNote(day);
    await vault.storage.writeText(path, '#tylog.ref-note("p")[Ann]');
    final opened = <String>[];
    final tapped = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: journal(
          JournalFeed(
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
      ),
    );
    await openDay(tester, '2026-08-04');
    await pumpUntilFound(tester, find.byType(AnthorumReadView));

    await tapReadLink(tester, 'Ann');
    expect(tapped.single, startsWith('#tylog.ref-note("p")'));
    expect(opened, isEmpty);

    await tester.tap(find.text(compactHumanDate(day)));
    expect(opened, [path]);
  });

  testWidgets('journal days are flat rows: arrow opens here, title a page', (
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
        home: journal(
          JournalFeed(
            vault: vault,
            index: VaultIndex(
              notesByPath: {secondPath: second, firstPath: first},
              backlinksByTarget: const {},
            ),
            onOpenPath: opened.add,
          ),
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('First day'));
    await pumpUntilFound(tester, find.text('Second day'));

    expect(find.byType(Card), findsNothing);
    for (final day in [first, second]) {
      final row = find.byKey(ValueKey('journal-day-${day.date}'));
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.byIcon(Icons.expand_more)),
        findsOneWidget,
      );
    }
    // Newest first, one hairline after each day.
    expect(
      tester.getTopLeft(find.text('First day')).dy,
      lessThan(tester.getTopLeft(find.text('Second day')).dy),
    );
    expect(find.byType(Divider), findsNWidgets(2));

    // The arrow opens the day in place and closes it again.
    await openDay(tester, '2026-08-04');
    await pumpUntilFound(tester, find.byType(AnthorumReadView));
    expect(opened, isEmpty);
    expect(find.text('Second day'), findsOneWidget);
    await openDay(tester, '2026-08-04');
    expect(find.byType(AnthorumReadView), findsNothing);

    await tester.tap(find.text(compactHumanDate(DateTime(2026, 8, 4))));
    expect(opened, [firstPath]);
  });

  testWidgets('journal table tap opens the day page', (tester) async {
    final base = await Directory.systemTemp.createTemp(
      'anthorum_journal_card_',
    );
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
        home: journal(
          JournalFeed(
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
      ),
    );
    await openDay(tester, '2026-08-04');
    await pumpUntilFound(tester, find.byType(Table));

    await tester.tap(find.byType(Table));
    expect(opened, [path]);
    expect(tapped, isEmpty);
  });

  testWidgets('a long today is first, the older days wait below it', (
    tester,
  ) async {
    final now = DateTime.now();
    final days = [
      for (var i = 0; i < 5; i++) DateTime(now.year, now.month, now.day - i),
    ];
    final base = await seedJournalVault([
      for (final day in days) MapEntry(day, longJournalBody()),
    ]);
    addTearDown(() => teardownJournalVault(base));

    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    // The app opens on the Journal, no tap needed.
    final today = find.text('Today · ${compactHumanDate(days[0])}');
    await pumpUntilFound(tester, today);
    await pumpUntilFound(tester, find.byType(AnthorumRichEditor));

    expect(today, findsOneWidget);
    expect(find.byType(AnthorumRichEditor), findsOneWidget);
    // Lazy: rows far below the fold are not built, so their files are unread.
    expect(dayRows(), findsNothing);
    await settleJournalVault(tester, base);
  });

  testWidgets('a short today shows the older days as rows, newest first', (
    tester,
  ) async {
    final now = DateTime.now();
    final days = [
      for (var i = 0; i < 40; i++) DateTime(now.year, now.month, now.day - i),
    ];
    final base = await seedJournalVault([
      MapEntry(days[0], ''), // today: heading only, cannot fill the screen
      for (final day in days.skip(1)) MapEntry(day, longJournalBody()),
    ]);
    addTearDown(() => teardownJournalVault(base));

    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    await pumpUntilFound(tester, find.text('Write something…'));
    expect(find.text('Write something…'), findsOneWidget);
    await pumpUntilFound(tester, dayRows());

    double top(DateTime day) =>
        tester.getTopLeft(find.text(compactHumanDate(day))).dy;
    expect(top(days[1]), lessThan(top(days[2])));
    // One line each: no day is open until its arrow is tapped.
    expect(find.byType(AnthorumReadView), findsNothing);
    expect(dayRows().evaluate().length, lessThan(days.length - 1));
    await settleJournalVault(tester, base);
  });
}
