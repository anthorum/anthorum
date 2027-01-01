// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_core/models.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/knowledge_screen.dart';
import 'package:anthorum/vault.dart' show Vault;
import '../support/memory_vault.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum/widgets/journal_feed.dart';
import 'package:anthorum/widgets/compact_date_title.dart';
import '../support/incoming_screen.dart';
import '../support/main_places.dart';
import '../support/notifications.dart';
import 'support/mobile_home.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();
  Finder inSearch(Finder finder) =>
      find.descendant(of: find.byType(KnowledgeScreen), matching: finder);

  for (final (destination, mode) in [(0, 'normal'), (2, 'library')]) {
    testWidgets('back from Search opened on $mode returns there', (
      tester,
    ) async {
      final home = await mountToday(tester, const Size(400, 800));
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(barIndex(destination));
      await tester.pumpAndSettle();
      await tester.tap(mainPlace('Search'));
      await tester.pumpAndSettle();
      expect(find.byType(KnowledgeScreen), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(KnowledgeScreen), findsNothing);
      expect(home.primaryDestination, destination);
      expect(home.mode, mode);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Search shows the bottom bar at 400 wide', (tester) async {
    await mountToday(tester, const Size(400, 800));
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    expect(inSearch(find.byType(NavigationBar)), findsOneWidget);
    expect(
      tester
          .widget<NavigationBar>(inSearch(find.byType(NavigationBar)))
          .selectedIndex,
      2,
    );
    expect(inSearch(find.byType(NavigationRail)), findsNothing);
  });

  testWidgets('Search shows the rail at 1100 wide', (tester) async {
    await mountToday(tester, const Size(1100, 800));
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    expect(inSearch(find.byType(NavigationRail)), findsOneWidget);
    expect(
      tester
          .widget<NavigationRail>(inSearch(find.byType(NavigationRail)))
          .selectedIndex,
      2,
    );
    expect(inSearch(find.byType(NavigationBar)), findsNothing);
  });

  testWidgets('Search opens without moving the bar', (tester) async {
    await mountToday(tester, const Size(400, 800));
    final before = tester.getRect(find.byType(NavigationBar));
    await tester.tap(mainPlace('Search'));
    await tester.pump();
    expect(tester.getRect(inSearch(find.byType(NavigationBar))), before);
  });

  for (final (destination, mode) in [(2, 'library'), (0, 'normal')]) {
    testWidgets('Search destination $destination returns to its screen', (
      tester,
    ) async {
      final home = await mountToday(tester, const Size(400, 800));
      await tester.tap(mainPlace('Search'));
      await tester.pumpAndSettle();
      tester
          .widget<NavigationBar>(inSearch(find.byType(NavigationBar)))
          .onDestinationSelected!(barIndex(destination));
      await tester.pumpAndSettle();
      expect(find.byType(KnowledgeScreen), findsNothing);
      expect(home.primaryDestination, destination);
      expect(home.mode, mode);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        barIndex(destination),
      );
    });
  }

  // P30, 23 December: Graph changed the view under Search, out of sight.
  testWidgets('More, Graph from Search shows the graph; Back is Search', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(400, 800));
    // More shows Graph once a page links to another.
    final path = home.workspace.note as String;
    home.workspace.index = VaultIndex(
      notesByPath: {
        path: NoteRef(id: 'o', path: path, title: 'Open', outgoingLinks: []),
      },
      backlinksByTarget: {
        path: ['notes/ana.typ'],
      },
    );
    home.workspace.notifyListeners();
    await tester.pump();
    Future<void> openGraph() async {
      await tester.tap(inSearch(mainPlace('More')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Graph').last);
      // The graph's own loading may turn for as long as it lasts.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    await openGraph();
    expect(find.byType(KnowledgeScreen), findsNothing);
    expect(home.mode, 'graph');
    expect(home.primaryDestination, 0);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeScreen), findsOneWidget);
    expect(home.mode, 'normal');

    // Again, and with the graph already under Search.
    await openGraph();
    expect(home.mode, 'graph');
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    await openGraph();
    expect(find.byType(KnowledgeScreen), findsNothing);
    expect(home.mode, 'graph');
    await tester.pumpWidget(const SizedBox());
  });

  // The News desk and Channels under More open such a table.
  testWidgets('a table opened over Search is shown; Back is Search', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(400, 800));
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    unawaited(home.openEntityKindTableForTesting('person'));
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeScreen), findsNothing);
    expect(home.mode, 'database');
    expect(home.primaryDestination, 2);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeScreen), findsOneWidget);
    expect(home.mode, 'normal');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a page opened over Search is shown, not left under it', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(400, 800));
    await prepareSearchResult(home);
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    unawaited(home.openReferenceForTesting('#tylog.ref-note("run")[Run]'));
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeScreen), findsNothing);
    expect(home.note, 'notes/run.typ');
    expect(home.mode, 'normal');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Search rail Journal tap leaves Search', (tester) async {
    final home = await mountToday(tester, const Size(1100, 800));
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    tester
        .widget<NavigationRail>(inSearch(find.byType(NavigationRail)))
        .onDestinationSelected!(0);
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeScreen), findsNothing);
    expect(home.primaryDestination, 0);
    expect(find.byType(JournalFeed), findsOneWidget);
    expect(
      tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex,
      0,
    );
  });

  testWidgets('More keeps Search open', (tester) async {
    await mountToday(tester, const Size(400, 800));
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    tester
        .widget<NavigationBar>(inSearch(find.byType(NavigationBar)))
        .onDestinationSelected!(3);
    await tester.pumpAndSettle();
    expect(find.byType(AppSheet), findsOneWidget);
    expect(find.byType(KnowledgeScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(AppSheet))).pop();
    await tester.pumpAndSettle();
  });

  testWidgets('Library from Problems leaves the Search under it too', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(400, 800));
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    tester
        .widget<NavigationBar>(inSearch(find.byType(NavigationBar)))
        .onDestinationSelected!(3);
    await tester.pumpAndSettle();
    // A link to a page that is not there: one problem.
    final index = home.workspace.index as VaultIndex;
    home.workspace.index = VaultIndex(
      notesByPath: index.notesByPath,
      backlinksByTarget: index.backlinksByTarget,
      problems: const [
        PkmsProblem(
          code: 'unresolved-link',
          severity: PkmsSeverity.warning,
          subject: 'notes/current.typ',
          message: 'gone',
        ),
      ],
    );
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Incoming').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final problems = find.widgetWithText(FilledButton, 'Problems');
    await revealInIncoming(tester, problems);
    await tester.tap(problems);
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeScreen), findsOneWidget);
    tester
        .widget<NavigationBar>(inSearch(find.byType(NavigationBar)))
        .onDestinationSelected!(1);
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeScreen), findsNothing);
    expect(home.mode, 'library');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('missing pages are not made in a box opened meanwhile', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(400, 800));
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    tester
        .widget<NavigationBar>(inSearch(find.byType(NavigationBar)))
        .onDestinationSelected!(3);
    await tester.pumpAndSettle();
    final index = home.workspace.index as VaultIndex;
    home.workspace.index = VaultIndex(
      notesByPath: index.notesByPath,
      backlinksByTarget: index.backlinksByTarget,
      problems: const [
        PkmsProblem(
          code: 'broken-link',
          severity: PkmsSeverity.warning,
          subject: 'notes/current.typ',
          message: 'unresolved link: Nowhere',
        ),
      ],
    );
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Incoming').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final problems = find.widgetWithText(FilledButton, 'Problems');
    await revealInIncoming(tester, problems);
    await tester.tap(problems);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Triage').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('missing-page-Nowhere')));
    await tester.pumpAndSettle();
    final other = MemoryVault();
    home.workspace.vault = Vault.withStorage(other);
    await tester.tap(
      find.descendant(
        of: find.byType(TriageMissingPagesScreen),
        matching: find.byType(FilledButton),
      ),
    );
    await tester.pumpAndSettle();
    expect(other.files, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Search opens from the Library bar, its header has no icon', (
    tester,
  ) async {
    await mountToday(tester, const Size(400, 800));
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(1);
    await tester.pumpAndSettle();
    expect(mainPlace('Search'), findsOneWidget);
    expect(find.byKey(const Key('page-header-search')), findsNothing);
    // W66.N17: one More, in the nav bar; the header has none.
    expect(find.byKey(const Key('page-header-more')), findsNothing);
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeScreen), findsOneWidget);
    // Search is highlighted: it is a place of its own.
    expect(
      tester
          .widget<NavigationBar>(inSearch(find.byType(NavigationBar)))
          .selectedIndex,
      2,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Search from Notes looks in articles too when Notes holds them', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(400, 800));
    Future<String?> kindFrom(Set<String> extensions) async {
      home.workspace.enabledExtensions.value = extensions;
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(1);
      await tester.pumpAndSettle();
      await tester.tap(mainPlace('Search'));
      await tester.pumpAndSettle();
      final kind = tester
          .widget<KnowledgeScreen>(find.byType(KnowledgeScreen))
          .initialKind;
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      return kind;
    }

    expect(await kindFrom({'research'}), 'Pages');
    expect(await kindFrom({}), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Search result opens editor and back returns to Search', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(400, 800));
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    tester
        .widget<KnowledgeScreen>(find.byType(KnowledgeScreen))
        .onOpenNote('notes/current.typ');
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeScreen), findsNothing);
    expect(home.workspace.note, 'notes/current.typ');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(home.primaryDestination, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a Search result that cannot open keeps Search and says why', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(400, 800));
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    final storage = home.workspace.vault.storage as GatedStorage;
    storage.failWrites = true;
    dirty(home);
    tester
        .widget<KnowledgeScreen>(find.byType(KnowledgeScreen))
        .onOpenNote('notes/current.typ');
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeScreen), findsOneWidget);
    expect(home.primaryDestination, 3);
    expect(home.workspace.note, 'daily/2026/10/2026-10-14.typ');
    expect(
      find.text(
        "Couldn't open that page. Try again, or search for it by name.",
      ),
      findsOneWidget,
    );
    storage.failWrites = false;
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tapping a Search result keeps the mobile shell route alive', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(400, 800));
    await _openCervejariaResult(tester, home);
    expect(home.workspace.note, 'notes/cervejaria.typ');
    expect(find.byType(HomeScreen, skipOffstage: false), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tapping a Search result keeps the rail shell route alive', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(1100, 800));
    expect(find.byType(NavigationRail), findsOneWidget);
    await prepareSearchResult(home);
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.hintText ==
                'Search pages, tasks, and attachments',
      ),
      'cervejaria',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cervejaria'));
    await tester.pumpAndSettle();
    expect(home.workspace.note, 'notes/cervejaria.typ');
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tapping a daily Cyrillic Search result opens that daily note', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(1100, 800));
    await _showRunSearch(tester, home);
    expect(find.text('Sat, April 1, 2023'), findsOneWidget);
    await tester.tap(find.text('Sat, April 1, 2023'));
    await tester.pumpAndSettle();
    expect(home.workspace.note, 'daily/2023/04/2023-04-01.typ');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a past day opened from Search has a readable title on a phone', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(370, 890));
    await prepareSearchResult(home);
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.hintText ==
                'Search pages, tasks, and attachments',
      ),
      'пробежка',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sat, April 1, 2023'));
    await tester.pumpAndSettle();
    final title = find.descendant(
      of: find.byType(CompactDateTitle),
      matching: find.byType(Text),
    );
    // Each of the two rendered lines must stay at a readable height.
    expect(tester.getRect(title).height / 2, greaterThanOrEqualTo(12));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tapping an entity Cyrillic Search result opens that note', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(1100, 800));
    await _showRunSearch(tester, home);
    expect(find.text('Пробежка'), findsOneWidget);
    await tester.tap(find.text('Пробежка'));
    await tester.pumpAndSettle();
    expect(home.workspace.note, 'notes/run.typ');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('back from a Search result returns to Search, not empty Today', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(400, 800));
    await prepareSearchResult(home);
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    final searchField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.hintText == 'Search pages, tasks, and attachments',
    );
    await tester.enterText(searchField, 'cervejaria');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cervejaria'));
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(KnowledgeScreen), findsOneWidget);
    expect(home.primaryDestination, 3);
    expect(
      tester.widget<TextField>(searchField).controller!.text,
      'cervejaria',
    );
    expect(find.text('Cervejaria'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Search opens before presets load and a later tab wins', (
    tester,
  ) async {
    final storage = GatedStorage();
    final home = await mount(tester, storage);
    await storage.writeText(
      '_system/saved-searches.json',
      '{"schema":1,"searches":[]}',
    );
    final release = Completer<void>();
    storage.gatedReadPath = '_system/saved-searches.json';
    storage.readGate = release.future;
    final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    await tester.tap(mainPlace('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(storage.blockedReads, 1);
    expect(home.primaryDestination, 3);
    expect(find.widgetWithText(AppBar, 'Search'), findsOneWidget);
    // The field is there at once: no bare spinner.
    expect(find.byType(KnowledgeScreen), findsOneWidget);
    Navigator.of(
      tester.element(find.byType(HomeScreen, skipOffstage: false)),
    ).pop();
    await tester.pumpAndSettle();
    nav.onDestinationSelected!(1);
    await tester.pump();
    release.complete();
    await tester.pumpAndSettle();
    expect(home.primaryDestination, 2);
    expect(home.mode, 'library');
    expect(find.byType(KnowledgeScreen), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}

Future<void> _showRunSearch(WidgetTester tester, dynamic home) async {
  await prepareSearchResult(home);
  await tester.tap(mainPlace('Search'));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.hintText == 'Search pages, tasks, and attachments',
    ),
    'пробежка',
  );
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pumpAndSettle();
}

Future<void> _openCervejariaResult(WidgetTester tester, dynamic home) async {
  await prepareSearchResult(home);
  await tester.tap(mainPlace('Search'));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.hintText == 'Search pages, tasks, and attachments',
    ),
    'cervejaria',
  );
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Cervejaria'));
  await tester.pumpAndSettle();
}
