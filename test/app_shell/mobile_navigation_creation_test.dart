import 'dart:convert';
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/database/note_persistence.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/page_header.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/knowledge_screen.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum/models.dart';
import 'package:anthorum_core/search_index.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show extensionSettingsPath, optionalBuiltInExtensions;
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/widgets/idea_hub.dart';
import 'package:anthorum/widgets/linked_references.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/article_jobs.dart';
import 'package:file_picker/file_picker.dart';
import 'package:cross_file/cross_file.dart';
import 'package:anthorum/widgets/audio_sheets.dart';
import 'package:anthorum/widgets/audio_note_screen.dart';
import 'package:anthorum/widgets/screenshot_strip.dart';
import 'package:anthorum/widgets/screenshot_view.dart';
import 'package:anthorum/widgets/sync_dashboard.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:anthorum/widgets/journal_feed.dart';
import 'package:anthorum/widgets/compact_date_title.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_flashcards/src/flashcards_screen.dart';

import '../support/main_places.dart';

Future<void> _emptyStartup() async {}

Future<dynamic> _mount(WidgetTester tester, _GatedStorage storage) async {
  await storage.writeText('notes/current.typ', 'Original');
  // Every extension on, as the vault's own choice: these tests walk the
  // full app (CX.3).
  await storage.writeText(
    extensionSettingsPath,
    jsonEncode({
      'enabled': {for (final id in optionalBuiltInExtensions.keys) id: true},
      'inferred': 1,
    }),
  );
  await tester.pumpWidget(
    const MaterialApp(home: HomeScreen(startup: _emptyStartup)),
  );
  await tester.pumpAndSettle();
  final dynamic home = tester.state(find.byType(HomeScreen));
  home.workspace.vault = Vault.withStorage(storage);
  home.workspace.enabledExtensions.value = optionalBuiltInExtensions.keys
      .toSet();
  home.workspace.index = const VaultIndex(
    notesByPath: {},
    backlinksByTarget: {},
  );
  home.workspace.replaceNote('notes/current.typ', 'Original');
  home.sourceController.text = 'Original';
  home.richController.loadSource('Original');
  home.workspace.notifyListeners();
  await tester.pump();
  return home;
}

Future<dynamic> _mountToday(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final home = await _mount(tester, _GatedStorage());
  const path = 'daily/2026/10/2026-10-14.typ';
  await home.workspace.vault.storage.writeText(path, 'Original');
  home.workspace.replaceNote(path, 'Original');
  home.workspace.notifyListeners();
  await tester.pumpAndSettle();
  return home;
}

Future<dynamic> _mountEntityDatabase(WidgetTester tester) async {
  final home = await _mountToday(tester, const Size(400, 800));
  final notes = <NoteRef>[
    const NoteRef(
      id: 'ana',
      path: 'notes/ana.typ',
      title: 'Ana',
      kind: 'person',
      outgoingLinks: [],
    ),
    const NoteRef(
      id: 'bea',
      path: 'notes/bea.typ',
      title: 'Bea',
      kind: 'person',
      partOf: ['proj'],
      outgoingLinks: [],
    ),
    const NoteRef(
      id: 'proj',
      path: 'notes/proj.typ',
      title: 'Project',
      kind: 'project',
      outgoingLinks: [],
    ),
  ];
  final storage = home.workspace.vault.storage as _GatedStorage;
  for (final note in notes) {
    await storage.writeText(
      note.path,
      '#show: tylog.note.with(id: "${note.id}", title: "${note.title}", kind: "${note.kind}")\n',
    );
  }
  home.workspace.index = VaultIndex(
    notesByPath: {for (final note in notes) note.path: note},
    backlinksByTarget: const {},
  );
  home.workspace.notifyListeners();
  final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
  nav.onDestinationSelected!(1);
  await tester.pumpAndSettle();
  return home;
}

void _dirty(dynamic home) {
  home.sourceController.text = 'Unsaved edit';
  home.workspace.edit('Unsaved edit');
}

Finder _entityField(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Finder _entityKeyedField(String key) => find.descendant(
  of: find.byKey(ValueKey(key)),
  matching: find.byType(TextField),
);

Future<void> _selectEntityKind(WidgetTester tester, String value) async {
  await tester.tap(find.byKey(const ValueKey('entity-kind')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(value).last);
  await tester.pumpAndSettle();
}

Future<void> _selectLibraryTab(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const Key('kind-menu')));
  await tester.pumpAndSettle();
  final item = find.byKey(ValueKey('library-kind-$label'));
  await tester.ensureVisible(item);
  await tester.tap(item);
  await tester.pumpAndSettle();
  expect(find.widgetWithText(TextButton, label), findsOneWidget);
}

Future<void> _prepareSearchResult(dynamic home) async {
  final storage = home.workspace.vault.storage as _GatedStorage;
  await storage.writeText('notes/cervejaria.typ', 'cervejaria');
  await storage.writeText(
    'notes/run.typ',
    '#show: tylog.note.with(id: "run", title: "Пробежка")\n',
  );
  await storage.writeText(
    'daily/2023/04/2023-04-01.typ',
    '#show: tylog.note.with(id: "2023-04-01", title: "2023-04-01", kind: "daily")\n'
        '- #tylog.ref-note("Пробежка")[Пробежка]\n',
  );
  final index = VaultIndex(
    notesByPath: {
      'notes/cervejaria.typ': const NoteRef(
        id: 'cervejaria',
        path: 'notes/cervejaria.typ',
        title: 'Cervejaria',
        outgoingLinks: [],
      ),
      'notes/run.typ': const NoteRef(
        id: 'run',
        path: 'notes/run.typ',
        title: 'Пробежка',
        outgoingLinks: [],
      ),
      'daily/2023/04/2023-04-01.typ': const NoteRef(
        id: '2023-04-01',
        path: 'daily/2023/04/2023-04-01.typ',
        title: '2023-04-01',
        kind: 'daily',
        outgoingLinks: ['Пробежка'],
      ),
    },
    backlinksByTarget: const {},
  );
  home.workspace.index = index;
  home.workspace.searchIndex.replaceWith(
    await PkmsSearchIndex.buildStorage(storage, index),
  );
  home.workspace.searchReady = true;
  home.workspace.notifyListeners();
}

Future<void> _showRunSearch(WidgetTester tester, dynamic home) async {
  await _prepareSearchResult(home);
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
  await _prepareSearchResult(home);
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

/// A database opened over the Library, not one of the Library's own lists.
final _openDatabase = find.byWidgetPredicate(
  (widget) => widget is DatabaseScreen && widget.list == null,
);

void main() {
  group('Library database destination', () {
    testWidgets('Open database shows the database inside the Library', (
      tester,
    ) async {
      final home = await _mountEntityDatabase(tester);
      await home.openEntityKindTableForTesting('person');
      await tester.pumpAndSettle();
      expect(find.byType(DatabaseScreen), findsOneWidget);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        1,
      );
      expect(home.mode, 'database');
      expect(home.primaryDestination, 2);
      expect(find.textContaining('· 2'), findsWidgets);
    });

    // ND.13: opened while the index was still being built, it stayed at 0.
    testWidgets('a database open during a scan fills when it ends', (
      tester,
    ) async {
      final home = await _mountEntityDatabase(tester);
      final full = home.workspace.index as VaultIndex;
      home.workspace.index = VaultIndex(
        notesByPath: {},
        backlinksByTarget: const {},
      );
      await home.openEntityKindTableForTesting('person');
      await tester.pumpAndSettle();
      expect(find.textContaining('· 0'), findsWidgets);
      home.workspace.index = full;
      home.workspace.indexRevision++;
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.textContaining('· 2'), findsWidgets);
    });

    // W55.T77, T78 (device pass): one header row, and New knows the kind.
    testWidgets('the database is the only header row and has the back step', (
      tester,
    ) async {
      final home = await _mountEntityDatabase(tester);
      await home.openEntityKindTableForTesting('person');
      await tester.pumpAndSettle();
      expect(find.byType(PageHeader), findsNothing);
      await tester.tap(
        find.descendant(
          of: find.byType(DatabaseScreen),
          matching: find.byType(BackButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(home.mode, 'library');
      expect(find.byType(PageHeader), findsOneWidget);
    });

    testWidgets('New in a kind database starts with that kind', (tester) async {
      final home = await _mountEntityDatabase(tester);
      await home.openEntityKindTableForTesting('person');
      await tester.pumpAndSettle();
      await tester.tap(find.text('New'));
      await tester.pumpAndSettle();
      expect(find.text('New person or place'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextField, 'person'),
        ),
        findsOneWidget,
      );
    });

    // W55.T75: the keyboard must not cover the peek.
    testWidgets('the record peek stays above the keyboard', (tester) async {
      final home = await _mountEntityDatabase(tester);
      await home.openEntityKindTableForTesting('person');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('record-card-0')));
      await tester.pumpAndSettle();
      final keyboard = tester.view.physicalSize.height * 0.4;
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final keyboardTop =
          (tester.view.physicalSize.height - keyboard) /
          tester.view.devicePixelRatio;
      expect(
        tester.getBottomLeft(find.byType(AppSheet)).dy,
        lessThanOrEqualTo(keyboardTop + 0.5),
      );
    });

    testWidgets('system back returns from the database to the Library', (
      tester,
    ) async {
      final home = await _mountEntityDatabase(tester);
      await home.openEntityKindTableForTesting('person');
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_openDatabase, findsNothing);
      expect(home.mode, 'library');
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        1,
      );
    });

    testWidgets(
      'part of filtering and replacement keep one Library back step',
      (tester) async {
        final home = await _mountEntityDatabase(tester);
        await home.openEntityKindTableForTesting('person', partOfId: 'proj');
        await tester.pumpAndSettle();
        expect(find.textContaining('· 1'), findsWidgets);
        await home.openEntityKindTableForTesting('project');
        await tester.pumpAndSettle();
        expect(find.byType(DatabaseScreen), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(home.mode, 'library');
        expect(_openDatabase, findsNothing);
      },
    );

    testWidgets('opening a card then Open page leaves the database', (
      tester,
    ) async {
      final home = await _mountEntityDatabase(tester);
      await home.openEntityKindTableForTesting('person');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('record-card-0')));
      await tester.pumpAndSettle();
      expect(find.byType(AppSheet), findsOneWidget);
      await tester.tap(find.text('Open page'));
      await tester.pumpAndSettle();
      expect(home.mode, isNot('database'));
      expect(_openDatabase, findsNothing);
    });

    testWidgets('selecting Journal leaves the database', (tester) async {
      final home = await _mountEntityDatabase(tester);
      await home.openEntityKindTableForTesting('person');
      await tester.pumpAndSettle();
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(0);
      await tester.pumpAndSettle();
      expect(home.primaryDestination, 0);
      expect(find.byType(JournalFeed), findsOneWidget);
      expect(_openDatabase, findsNothing);
    });
  });
  FlutterLocalNotificationsPlatform.instance = _FakeNotificationsPlatform();

  testWidgets('screenshot notes open in ScreenshotView until edited', (
    tester,
  ) async {
    final home = await _mountToday(tester, const Size(400, 800));
    final storage = home.workspace.vault.storage as _GatedStorage;
    const screenshotPath = 'screenshots/shot.typ';
    const regularPath = 'notes/regular.typ';
    await storage.writeText(screenshotPath, '== Description\nA screenshot');
    await storage.writeText(regularPath, 'A regular note');
    home.workspace.index = const VaultIndex(
      notesByPath: {
        screenshotPath: NoteRef(
          id: 'shot',
          path: screenshotPath,
          title: 'Screenshot',
          kind: 'screenshot',
          outgoingLinks: [],
        ),
        regularPath: NoteRef(
          id: 'regular',
          path: regularPath,
          title: 'Regular',
          outgoingLinks: [],
        ),
      },
      backlinksByTarget: {},
    );
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();

    tester.widget<TodayPage>(find.byType(TodayPage)).onOpenPath(screenshotPath);
    await tester.pumpAndSettle();
    expect(find.byType(ScreenshotView), findsOneWidget);
    expect(find.byType(AnthorumRichEditor), findsNothing);

    // Android's Back goes where the arrow goes, it does not leave the app.
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(ScreenshotView), findsNothing);
    tester.widget<TodayPage>(find.byType(TodayPage)).onOpenPath(screenshotPath);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
    expect(find.byType(AnthorumRichEditor), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    tester.widget<TodayPage>(find.byType(TodayPage)).onOpenPath(regularPath);
    await tester.pumpAndSettle();
    expect(find.byType(ScreenshotView), findsNothing);
    expect(find.byType(AnthorumRichEditor), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    tester.widget<TodayPage>(find.byType(TodayPage)).onOpenPath(screenshotPath);
    await tester.pumpAndSettle();
    expect(find.byType(ScreenshotView), findsOneWidget);
    expect(find.byType(AnthorumRichEditor), findsNothing);
  });

  for (final destination in [2]) {
    testWidgets('system back from destination $destination returns to Today', (
      tester,
    ) async {
      final home = await _mountToday(tester, const Size(400, 800));
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(barIndex(destination));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(home.primaryDestination, 0);
      expect(home.mode, 'normal');
      await tester.pumpWidget(const SizedBox());
    });
  }

  const places = ['Journal', 'Library', 'Search', 'More'];

  testWidgets('the bar has four places, the app opens on the Journal', (
    tester,
  ) async {
    await _mountToday(tester, const Size(400, 800));
    final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect([
      for (final d in nav.destinations) (d as NavigationDestination).label,
    ], places);
    expect(nav.selectedIndex, 0);
    expect(find.widgetWithText(AppBar, 'Journal'), findsOneWidget);
    // Search is a place: no magnifying glass in the app bar beside it.
    expect(find.byKey(const Key('page-header-search')), findsNothing);
    expect(find.byType(JournalFeed), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the rail has the same four places', (tester) async {
    await _mountToday(tester, const Size(1440, 900));
    final nav = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect([for (final d in nav.destinations) (d.label as Text).data], places);
    expect(nav.selectedIndex, 0);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (destination, mode) in [(0, 'normal'), (2, 'library')]) {
    testWidgets('back from Search opened on $mode returns there', (
      tester,
    ) async {
      final home = await _mountToday(tester, const Size(400, 800));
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

  Finder inSearch(Finder finder) =>
      find.descendant(of: find.byType(KnowledgeScreen), matching: finder);

  testWidgets('Search shows the bottom bar at 400 wide', (tester) async {
    await _mountToday(tester, const Size(400, 800));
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
    await _mountToday(tester, const Size(1100, 800));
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
    await _mountToday(tester, const Size(400, 800));
    final before = tester.getRect(find.byType(NavigationBar));
    await tester.tap(mainPlace('Search'));
    await tester.pump();
    expect(tester.getRect(inSearch(find.byType(NavigationBar))), before);
  });

  for (final (destination, mode) in [(2, 'library'), (0, 'normal')]) {
    testWidgets('Search destination $destination returns to its screen', (
      tester,
    ) async {
      final home = await _mountToday(tester, const Size(400, 800));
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
    final home = await _mountToday(tester, const Size(400, 800));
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
    final home = await _mountToday(tester, const Size(400, 800));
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
    final home = await _mountToday(tester, const Size(400, 800));
    await _prepareSearchResult(home);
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
    final home = await _mountToday(tester, const Size(1100, 800));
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
    await _mountToday(tester, const Size(400, 800));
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
    final home = await _mountToday(tester, const Size(400, 800));
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    tester
        .widget<NavigationBar>(inSearch(find.byType(NavigationBar)))
        .onDestinationSelected!(3);
    await tester.pumpAndSettle();
    for (final row in ['Settings', 'Maintenance', 'Problems']) {
      await tester.scrollUntilVisible(
        find.text(row).last,
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text(row).last);
      await tester.pumpAndSettle();
    }
    expect(find.byType(KnowledgeScreen), findsOneWidget);
    tester
        .widget<NavigationBar>(inSearch(find.byType(NavigationBar)))
        .onDestinationSelected!(1);
    await tester.pumpAndSettle();
    expect(find.byType(KnowledgeScreen), findsNothing);
    expect(home.mode, 'library');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Search opens from the Library bar, its header has no icon', (
    tester,
  ) async {
    await _mountToday(tester, const Size(400, 800));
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
    final home = await _mountToday(tester, const Size(400, 800));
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

  testWidgets('Library New creates a note page', (tester) async {
    final home = await _mountToday(tester, const Size(400, 800));
    final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    nav.onDestinationSelected!(1);
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('library-new'));
    expect(button, findsOneWidget);
    expect(
      find.descendant(of: button, matching: find.text('New')),
      findsOneWidget,
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byWidgetPredicate((w) => w is PopupMenuItem),
        matching: find.text('New page'),
      ),
    );
    await tester.pumpAndSettle();
    // AU.5: with no title, Create is off and the dialog stays open.
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Create'))
          .onPressed,
      isNull,
    );
    await tester.enterText(_entityField('Title'), 'Created from Library');
    await tester.pump();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(home.workspace.note, 'notes/Created from Library.typ');
    expect(
      await (home.workspace.vault.storage as _GatedStorage).exists(
        'notes/Created from Library.typ',
      ),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Library menu follows Research and remembers the chosen kind', (
    tester,
  ) async {
    final home = await _mountToday(tester, const Size(360, 800));
    Future<void> go(int destination) async {
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(barIndex(destination));
      await tester.pumpAndSettle();
    }

    await go(2);
    await _selectLibraryTab(tester, 'Audio');
    expect(find.text('No recordings yet'), findsOneWidget);
    expect(
      find.text('Recordings you make or import show here.'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.graphic_eq), findsOneWidget);
    expect(find.text('Record'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsOneWidget);
    expect(find.text('Import file'), findsNothing);
    await go(0);
    await go(2);
    expect(find.widgetWithText(TextButton, 'Audio'), findsOneWidget);
    for (final research in [true, false]) {
      if (!research) {
        home.workspace.enabledExtensions.value = <String>{};
        home.workspace.notifyListeners();
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const Key('kind-menu')));
      await tester.pumpAndSettle();
      final items = tester
          .widgetList<MenuItemButton>(find.byType(MenuItemButton))
          .toList();
      expect(items.map((item) => (item.child as Text).data), [
        'Pages',
        if (research) 'Articles',
        'Screenshots',
        'Tasks',
        'Calendar',
        'Audio',
        'Boards',
      ]);
      for (final item in items) {
        expect(item.leadingIcon, isA<Icon>());
        if (item.key == const ValueKey('library-kind-Audio')) {
          expect((item.trailingIcon as Icon).icon, Icons.check);
        } else {
          expect(item.trailingIcon, isNull);
        }
      }
      await tester.tap(find.byKey(const ValueKey('library-kind-Audio')));
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox());
  });

  for (final (kind, label, value) in [
    ('Articles', 'Save link', 'https://example.org/river'),
    ('Tasks', 'New task', 'Pack the tent'),
    ('Calendar', 'New event', 'River walk'),
  ]) {
    testWidgets('Library $label saves from $kind', (tester) async {
      final home = await _mountToday(tester, const Size(400, 800));
      final storage = home.workspace.vault.storage as _GatedStorage;
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(barIndex(2));
      await tester.pumpAndSettle();
      await _selectLibraryTab(tester, kind);
      await tester.tap(find.widgetWithText(FloatingActionButton, label));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('library-add-text')), value);
      await tester.pump();
      await tester.tap(
        find.widgetWithText(FilledButton, kind == 'Articles' ? 'Save' : 'Add'),
      );
      await tester.pumpAndSettle();
      if (kind == 'Articles') {
        expect(await storage.exists(SharedArticle.parse(value)!.path), isTrue);
      } else {
        final paths = storage._files.keys.where(
          (path) =>
              path.endsWith('.typ') &&
              (kind != 'Tasks' || path.startsWith('daily/')),
        );
        expect(
          paths.map((path) => utf8.decode(storage._files[path]!)),
          contains(contains(value)),
        );
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the calendar in the Library fits a 360 dp phone', (
    tester,
  ) async {
    await _mountToday(tester, const Size(360, 800));
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(barIndex(2));
    await tester.pumpAndSettle();
    await _selectLibraryTab(tester, 'Calendar');
    expect(tester.getRect(find.text('Su')).right, lessThan(360));
    final month = find.ancestor(
      of: find.text('Su'),
      matching: find.byType(SingleChildScrollView),
    );
    expect(
      tester
          .state<ScrollableState>(
            find.descendant(of: month, matching: find.byType(Scrollable)).first,
          )
          .position
          .maxScrollExtent,
      0,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a new task shows before the scan that finds it', (tester) async {
    final home = await _mountToday(tester, const Size(400, 800));
    home.workspace.index = VaultIndex(
      notesByPath: {},
      backlinksByTarget: {},
      tasks: [],
    );
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(barIndex(2));
    await tester.pumpAndSettle();
    await _selectLibraryTab(tester, 'Tasks');
    final storage = home.workspace.vault.storage as _GatedStorage;
    final release = Completer<void>();
    storage.listGate = release.future;
    await tester.tap(find.widgetWithText(FloatingActionButton, 'New task'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('library-add-text')),
      'Pack the tent',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Pack the tent'), findsOneWidget);
    release.complete();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Screenshots Import saves a picture and its page', (
    tester,
  ) async {
    final original = FilePickerPlatform.instance;
    final picker = _PicturePicker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = original);
    final home = await _mountToday(tester, const Size(360, 800));
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(barIndex(2));
    await tester.pumpAndSettle();
    await _selectLibraryTab(tester, 'Screenshots');
    await tester.tap(find.widgetWithText(FloatingActionButton, 'Import'));
    await tester.pumpAndSettle();
    expect(picker.requested, FileType.image);
    final storage = home.workspace.vault.storage as _GatedStorage;
    final page = storage._files.keys.singleWhere(
      (path) => path.startsWith('screenshots/') && path.endsWith('.typ'),
    );
    final source = await storage.readText(page);
    expect(source, contains('kind: "screenshot"'));
    expect(source, contains('River map'));
    final asset = storage._files.keys.singleWhere(
      (path) => path.startsWith('assets/screenshots/') && path.endsWith('.png'),
    );
    expect(source, contains(asset));
    expect(await storage.readBytes(asset), picker.picture.bytes);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Book highlights: a Kindle file becomes a page per book', (
    tester,
  ) async {
    String clipping(String text, String place) =>
        '\ufeffTides (Velmar, Ona)\r\n- Your Highlight on page 1 | '
        'location $place | Added on Monday, June 3, 2024 10:11:12 PM\r\n\r\n'
        '$text\r\n==========\r\n';
    final original = FilePickerPlatform.instance;
    final file = _Clippings(clipping('The lamp was lit.', '10-12'));
    FilePickerPlatform.instance = _PicturePicker(file);
    addTearDown(() => FilePickerPlatform.instance = original);
    final home = await _mountToday(tester, const Size(400, 1400));
    final storage = home.workspace.vault.storage as _GatedStorage;
    await home.workspace.setExtensionEnabled('highlights', true);
    await tester.pumpAndSettle();

    Future<void> import() async {
      await tester.tap(mainPlace('More'));
      await tester.pumpAndSettle();
      for (final row in ['Settings', 'Extensions', 'Book highlights']) {
        await tester.ensureVisible(find.text(row).last);
        await tester.tap(find.text(row).last);
        await tester.pumpAndSettle();
      }
      await tester.tap(
        find.byKey(const ValueKey('extensions-highlights-import')),
      );
      await tester.pumpAndSettle();
    }

    Future<void> confirm() async {
      await tester.tap(find.byKey(const ValueKey('highlights-import-confirm')));
      await tester.pumpAndSettle();
    }

    await import();
    expect(find.text('Import 1 highlight?'), findsOneWidget);
    expect(find.text('From 1 book, 1 new page in Pages.'), findsOneWidget);
    // Nothing is written before the answer.
    expect(storage._files.keys, isNot(contains('notes/Tides.typ')));
    await confirm();
    var page = await storage.readText('notes/Tides.typ');
    expect(page, contains('kind: "book"'));
    expect(page, contains('[The lamp was lit.]'));
    final today = [
      for (final path in storage._files.keys)
        if (path.startsWith('daily/')) await storage.readText(path),
    ].join();
    expect(
      '$today${home.sourceController.text}',
      contains('- Highlights: Tides'),
    );

    await tester.pumpAndSettle(const Duration(seconds: 5));
    await import();
    expect(find.textContaining('Nothing new'), findsOneWidget);
    expect(await storage.readText('notes/Tides.typ'), page);

    file.text += clipping('It began with fog.', '20-21');
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await import();
    expect(find.text('From 1 book, added to their pages.'), findsOneWidget);
    await confirm();
    page = await storage.readText('notes/Tides.typ');
    expect('[The lamp was lit.]'.allMatches(page), hasLength(1));
    expect(page, contains('[It began with fog.]'));

    // The page stands open in the editor with words not saved yet.
    final open = home.workspace;
    open.replaceNote('notes/Tides.typ', page);
    open.notifyListeners();
    await tester.pumpAndSettle();
    open.edit('${open.source}\nMy own unsaved words.\n');
    file.text += clipping('The gulls slept.', '30-31');
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await import();
    await confirm();
    page = await storage.readText('notes/Tides.typ');
    expect(page, contains('My own unsaved words.'));
    expect(page, contains('[The gulls slept.]'));
    expect(open.source, page);

    file.text = 'Just a text file';
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await import();
    expect(
      find.text('No highlights found in My Clippings.txt'),
      findsOneWidget,
    );
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Books and PDFs: a book becomes a page with its chapters', (
    tester,
  ) async {
    final original = FilePickerPlatform.instance;
    final file = _Book();
    FilePickerPlatform.instance = _PicturePicker(file);
    addTearDown(() => FilePickerPlatform.instance = original);
    final home = await _mountToday(tester, const Size(400, 1400));
    final storage = home.workspace.vault.storage as _GatedStorage;

    // The book is read in an isolate, and the bar over it never settles.
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(done(), isTrue);
    }

    bool shows(Finder finder) => finder.evaluate().isNotEmpty;

    Future<void> openNew() async {
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(barIndex(2));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FloatingActionButton, 'New'));
      await tester.pumpAndSettle();
    }

    home.workspace.enabledExtensions.value = <String>{};
    // One that can take in the new pages.
    home.workspace.index = VaultIndex(notesByPath: {}, backlinksByTarget: {});
    await tester.pumpAndSettle();
    await openNew();
    expect(find.text('Import book or PDF'), findsNothing);
    await tester.tapAt(const Offset(1, 1));
    await tester.pumpAndSettle();
    await home.workspace.setExtensionEnabled('books', true);
    await tester.pumpAndSettle();

    await openNew();
    await tester.tap(find.text('Import book or PDF'));
    await until(() => shows(find.byKey(const ValueKey('book-import-confirm'))));
    expect(find.text('Import “The Made-up Book: a test”?'), findsOneWidget);
    expect(find.text('2 pages in Pages with 1 picture.'), findsOneWidget);
    // Nothing is written before the answer.
    bool ofBook(String path) => path.contains('Made-up Book');
    expect(storage._files.keys.where(ofBook), isEmpty);

    // A failed write is said in plain words, and importing again goes on.
    storage.failWrites = true;
    await tester.tap(find.byKey(const ValueKey('book-import-confirm')));
    await until(() => shows(find.textContaining('Import it again to go on')));
    expect(find.textContaining('FileSystemException'), findsNothing);
    storage.failWrites = false;
    await until(() => !shows(find.byType(SnackBar)));
    await openNew();
    await tester.tap(find.text('Import book or PDF'));
    await until(() => shows(find.byKey(const ValueKey('book-import-confirm'))));
    await tester.tap(find.byKey(const ValueKey('book-import-confirm')));
    // It opens the book's page.
    await until(() => home.sourceController.text.contains('== Chapters'));
    await tester.pumpAndSettle();
    final paths = storage._files.keys.where(ofBook).toList()..sort();
    expect(paths, hasLength(4));
    expect(paths.first, startsWith('assets/books/'));
    expect(paths.first, endsWith('.azw3'));
    expect(paths[1], startsWith('notes/The Made-up Book'));
    expect(paths[2], startsWith('notes/books/The Made-up Book'));
    final book = await storage.readText(paths[1]);
    expect(book, contains('kind: "book"'));
    expect(book, contains('[Original AZW3]'));
    final chapter = await storage.readText(paths[2]);
    expect(chapter, contains('kind: "chapter"'));
    expect(chapter, contains('#footnote[A note with _style_'));
    expect(
      storage._files.keys,
      contains(matches(RegExp(r'^assets/books/book-\w+/picture-1\.png$'))),
    );

    // The same book again opens its page.
    await until(
      () => home.workspace.index?.notes.any((it) => it.kind == 'book') ?? false,
    );
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await openNew();
    await tester.tap(find.text('Import book or PDF'));
    await until(() => shows(find.textContaining('is in your pages already')));
    expect(storage._files.keys.where(ofBook), hasLength(4));

    // Copy protection and other files say so instead.
    file.bytes = Uint8List.fromList(utf8.encode('Not a book'));
    // The page may still load a picture, so nothing settles here.
    await until(() => !shows(find.byType(SnackBar)));
    await openNew();
    await tester.tap(find.text('Import book or PDF'));
    await until(() => shows(find.byType(SnackBar)));
    expect(storage._files.keys.where(ofBook), hasLength(4));
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Boards creates a whiteboard and keeps GitHub and Notes', (
    tester,
  ) async {
    final home = await _mountToday(tester, const Size(400, 800));
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(barIndex(2));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('library-more')), findsNothing);
    await tester.tap(find.widgetWithText(FloatingActionButton, 'New'));
    await tester.pumpAndSettle();
    expect(find.text('New page'), findsOneWidget);
    expect(find.text('New person or place'), findsOneWidget);
    await tester.tapAt(const Offset(1, 1));
    await tester.pumpAndSettle();
    await _selectLibraryTab(tester, 'Boards');
    await tester.tap(find.byKey(const ValueKey('library-more')));
    await tester.pumpAndSettle();
    expect(find.text('New GitHub project board'), findsOneWidget);
    await tester.tapAt(const Offset(1, 1));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(FloatingActionButton, 'New whiteboard'),
    );
    await tester.pumpAndSettle();
    final storage = home.workspace.vault.storage as _GatedStorage;
    expect(
      storage._files.keys.where((p) => p.endsWith('.board.json')),
      hasLength(1),
    );
    expect(find.text('Whiteboard'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Library New is hidden outside the Library and with keyboard', (
    tester,
  ) async {
    final home = await _mountToday(tester, const Size(400, 800));
    final button = find.byKey(const ValueKey('library-new'));
    expect(button, findsNothing);
    final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    nav.onDestinationSelected!(0);
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    nav.onDestinationSelected!(1);
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    tester.view.resetViewInsets();
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    expect(home.primaryDestination, 3);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Library Notes leave room to scroll the last row above New', (
    tester,
  ) async {
    final home = await _mountToday(tester, const Size(400, 800));
    final storage = home.workspace.vault.storage as _GatedStorage;
    final notes = <String, NoteRef>{};
    for (var i = 0; i < 30; i++) {
      final title = 'Library row ${i.toString().padLeft(2, '0')}';
      final path = 'notes/$title.typ';
      await storage.writeText(path, title);
      notes[path] = NoteRef(
        id: title,
        path: path,
        title: title,
        outgoingLinks: const [],
      );
    }
    home.workspace.index = VaultIndex(
      notesByPath: notes,
      backlinksByTarget: const {},
    );
    home.workspace.notifyListeners();
    final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    nav.onDestinationSelected!(1);
    await tester.pumpAndSettle();
    final last = find.text('Library row 29');
    await tester.scrollUntilVisible(
      last,
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    final rowBottom = tester.getRect(last).bottom;
    final buttonTop = tester
        .getRect(find.byKey(const ValueKey('library-new')))
        .top;
    expect(rowBottom, lessThan(buttonTop));
    await tester.pumpWidget(const SizedBox());
  });

  for (final tab in [
    'Pages',
    'Articles',
    'Screenshots',
    'Tasks',
    'Calendar',
    'Audio',
  ]) {
    testWidgets('Library $tab system back returns to Today', (tester) async {
      final home = await _mountToday(tester, const Size(480, 800));
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(1);
      await tester.pumpAndSettle();
      await _selectLibraryTab(tester, tab);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(home.primaryDestination, 0);
      expect(home.mode, 'normal');
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Library lists each indexed note once (A24 W45.21)', (
    tester,
  ) async {
    // Sync deletes a file without touching its database row; the row must not
    // become an untappable Library entry.
    const kept = 'notes/kept.typ';
    const gone = 'notes/lighting.typ';
    final db = AnthorumDatabase(NativeDatabase.memory());
    await tester.runAsync(() async {
      // A header id that changed (W44 repairs) leaves the old row on the same
      // path: "Lighting and Color" listed twice on the A24.
      for (final (path, id) in [
        (kept, 'kept-old'),
        (kept, 'kept'),
        (gone, 'lighting'),
      ]) {
        await persistNoteSource(
          database: db,
          path: path,
          source: '#show: tylog.note.with(id: "$id", title: "$id")\n',
        );
      }
      await db.markNodeProjectionComplete(0);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          startup: _emptyStartup,
          databaseOpener: () async => db,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.entry = const VaultEntry(
      id: 'a24',
      name: 'A24',
      path: '/a24',
    );
    home.workspace.vault = Vault.withStorage(_GatedStorage());
    home.workspace.index = const VaultIndex(
      notesByPath: {
        // Rows keep the title from when they were projected; the index has
        // the current one (A24 showed `#text("Supervisor meeting brief")`).
        kept: NoteRef(
          id: 'kept',
          path: kept,
          title: 'Kept now',
          outgoingLinks: [],
        ),
      },
      backlinksByTarget: {},
    );
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(1);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<LibraryView>(find.byType(LibraryView))
          .index
          ?.notes
          .map((note) => (note.path, note.id, note.title)),
      [(kept, 'kept', 'Kept now')],
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Today note editor system back returns to Today', (tester) async {
    final home = await _mountToday(tester, const Size(400, 800));
    tester
        .widget<TodayPage>(find.byType(TodayPage))
        .onOpenPath('notes/current.typ');
    await tester.pumpAndSettle();
    expect(home.workspace.note, 'notes/current.typ');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(home.primaryDestination, 0);
    expect(find.byType(TodayPage), findsOneWidget);
    expect(home.workspace.note, isNot('notes/current.typ'));
    await tester.pumpWidget(const SizedBox());
  });

  for (final destination in [0, 2]) {
    testWidgets('note editor system back restores list $destination', (
      tester,
    ) async {
      final home = await _mountToday(tester, const Size(400, 800));
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(barIndex(destination));
      await tester.pumpAndSettle();
      if (destination == 2) {
        await _selectLibraryTab(tester, 'Tasks');
        tester
            .widget<LibraryView>(find.byType(LibraryView))
            .onOpenPath('notes/current.typ');
      } else {
        tester
            .widget<JournalFeed>(find.byType(JournalFeed))
            .onOpenPath('notes/current.typ');
      }
      await tester.pumpAndSettle();
      expect(home.mode, 'normal');
      expect(find.byType(JournalFeed), findsNothing);
      final hadBackArrow = find.byType(BackButton).evaluate().isNotEmpty;
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(home.mode, destination == 2 ? 'library' : 'normal');
      expect(
        find.byType(JournalFeed),
        destination == 2 ? findsNothing : findsOneWidget,
      );
      expect(hadBackArrow, isTrue);
      expect(home.primaryDestination, destination);
      if (destination == 2) {
        expect(find.widgetWithText(TextButton, 'Tasks'), findsOneWidget);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(home.primaryDestination, 0);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('shelf reading system back restores Library tab', (tester) async {
    final home = await _mountToday(tester, const Size(400, 800));
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(1);
    await tester.pumpAndSettle();
    await _selectLibraryTab(tester, 'Articles');
    tester
        .widget<LibraryView>(find.byType(LibraryView))
        .onReadPath('notes/current.typ');
    await tester.pumpAndSettle();
    expect(home.mode, 'read');
    final hadBackArrow = find.byType(BackButton).evaluate().isNotEmpty;
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(home.mode, 'library');
    expect(hadBackArrow, isTrue);
    expect(find.widgetWithText(TextButton, 'Articles'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Search result opens editor and back returns to Search', (
    tester,
  ) async {
    final home = await _mountToday(tester, const Size(400, 800));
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
    final home = await _mountToday(tester, const Size(400, 800));
    await tester.tap(mainPlace('Search'));
    await tester.pumpAndSettle();
    final storage = home.workspace.vault.storage as _GatedStorage;
    storage.failWrites = true;
    _dirty(home);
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
    final home = await _mountToday(tester, const Size(400, 800));
    await _openCervejariaResult(tester, home);
    expect(home.workspace.note, 'notes/cervejaria.typ');
    expect(find.byType(HomeScreen, skipOffstage: false), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tapping a Search result keeps the rail shell route alive', (
    tester,
  ) async {
    final home = await _mountToday(tester, const Size(1100, 800));
    expect(find.byType(NavigationRail), findsOneWidget);
    await _prepareSearchResult(home);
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

  testWidgets('create a person from an unresolved reference label', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final storage = _GatedStorage();
    final home = await _mount(tester, storage);
    final Future<void> action = home.openReferenceForTesting(
      '#tylog.ref-note("AndreSalino")[André Salino]',
    );
    await tester.pumpAndSettle();
    expect(find.text('André Salino'), findsOneWidget);
    await tester.tap(find.text('Page').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Person').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create').last);
    await tester.pumpAndSettle();
    await action;
    final source = await storage.readText('notes/André Salino.typ');
    expect(source, contains('id: "AndreSalino"'));
    expect(source, contains('title: "André Salino"'));
    expect(source, contains('kind: "person"'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('editor can create a person from a mention', (tester) async {
    final home = await _mountToday(tester, const Size(1100, 800));
    final editor = find.byKey(const Key('rich-journal-editor'));
    await tester.tap(editor);
    await tester.enterText(editor, '@Alice');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    await tester.tap(find.text('Create person'));
    await tester.pumpAndSettle();
    final source = await home.workspace.vault.storage.readText(
      'notes/Alice.typ',
    );
    expect(source, contains('title: "Alice"'));
    expect(source, contains('kind: "person"'));
    final id = RegExp(r'id: "([^"]+)"').firstMatch(source)!.group(1)!;
    expect(
      home.richController.document.toSource(),
      contains('ref-note("$id")'),
    );
    await tester.pumpWidget(const SizedBox());
  });

  for (final kind in ['person', 'note']) {
    testWidgets('editor creates a $kind from a full-name wiki link', (
      tester,
    ) async {
      final home = await _mountToday(tester, const Size(1100, 800));
      final editor = find.byKey(const Key('rich-journal-editor'));
      await tester.tap(editor);
      await tester.enterText(editor, '[[André Salino');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      await tester.tap(find.text('Create $kind'));
      await tester.pumpAndSettle();
      final source = await home.workspace.vault.storage.readText(
        'notes/André Salino.typ',
      );
      expect(source, contains('kind: "$kind"'));
      final id = RegExp(r'id: "([^"]+)"').firstMatch(source)!.group(1)!;
      expect(
        home.richController.document.toSource(),
        contains('ref-note("$id")'),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('tapping a daily Cyrillic Search result opens that daily note', (
    tester,
  ) async {
    final home = await _mountToday(tester, const Size(1100, 800));
    await _showRunSearch(tester, home);
    expect(find.text('Sat, April 1, 2023'), findsOneWidget);
    await tester.tap(find.text('Sat, April 1, 2023'));
    await tester.pumpAndSettle();
    expect(home.workspace.note, 'daily/2023/04/2023-04-01.typ');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'daily dock counts incoming and references and hides while typing',
    (tester) async {
      final home = await _mountToday(tester, const Size(360, 800));
      final editor = find.byType(AnthorumRichEditor);
      final before = tester.element(editor);
      final beforeBounds = tester.getRect(editor);
      final dayPath = home.workspace.note as String;
      const day = '2026-10-14';
      const linkedPath = 'notes/linked.typ';
      const shotPath = 'screenshots/shot-aaaaaaaaaaaaaaaa.typ';
      await home.workspace.vault.storage.writeText(
        linkedPath,
        'See #tylog.ref-note("2026-10-14")[this day]',
      );
      home.workspace.index = VaultIndex(
        notesByPath: {
          dayPath: NoteRef(
            id: day,
            path: dayPath,
            title: day,
            kind: 'daily',
            date: day,
            outgoingLinks: const [],
          ),
          linkedPath: const NoteRef(
            id: 'linked',
            path: linkedPath,
            title: 'Linked note',
            outgoingLinks: [day],
          ),
          shotPath: const NoteRef(
            id: 'shot-aaaaaaaaaaaaaaaa',
            path: shotPath,
            title: 'Daily screenshot',
            kind: 'screenshot',
            date: day,
            outgoingLinks: [],
          ),
          'audio/daily.typ': const NoteRef(
            id: 'daily-audio',
            path: 'audio/daily.typ',
            title: 'Daily audio',
            kind: 'audio',
            date: day,
            outgoingLinks: [],
          ),
        },
        backlinksByTarget: {
          dayPath: [linkedPath],
        },
      );
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      final incoming = find.byKey(const ValueKey('today-dock-incoming'));
      final refs = find.byKey(const ValueKey('today-dock-refs'));
      expect(
        find.descendant(of: incoming, matching: find.text('2')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: refs, matching: find.text('1')),
        findsOneWidget,
      );
      expect(find.byType(ScreenshotStrip), findsNothing);
      expect(find.byType(LinkedReferences), findsNothing);
      expect(tester.element(editor), same(before));
      final bounds = tester.getRect(editor);
      expect(bounds.top, beforeBounds.top);
      expect(bounds.left, beforeBounds.left);
      expect(bounds.width, beforeBounds.width);
      expect(bounds.height, beforeBounds.height - 48);
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      expect(tester.getRect(editor), bounds);
      await tester.tap(incoming);
      await tester.pumpAndSettle();
      expect(find.byType(ScreenshotStrip), findsOneWidget);
      expect(find.text('Incoming (2)'), findsOneWidget);
      expect(find.text('Daily screenshot'), findsOneWidget);
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
      await tester.tap(refs);
      await tester.pumpAndSettle();
      expect(find.byType(LinkedReferences), findsOneWidget);
      expect(find.text('Linked note'), findsOneWidget);
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('today-dock')), findsNothing);
      expect(tester.widget<TodayPage>(find.byType(TodayPage)).typing, isTrue);
      expect(tester.element(editor), same(before));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(incoming, findsOneWidget);
      expect(refs, findsOneWidget);
      expect(tester.element(editor), same(before));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('daily without incoming or backlinks has no dock chips', (
    tester,
  ) async {
    await _mountToday(tester, const Size(360, 800));
    expect(find.byKey(const ValueKey('today-dock-incoming')), findsNothing);
    expect(find.byKey(const ValueKey('today-dock-refs')), findsNothing);
    expect(find.byType(ScreenshotStrip), findsNothing);
    expect(find.byType(LinkedReferences), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('daily Incoming dock remains available across navigation', (
    tester,
  ) async {
    final home = await _mountToday(tester, const Size(360, 800));
    // Back from another tab opens the real today, not the fixture's day.
    final now = DateTime.now();
    final days = {
      RegExp(
        r'(\d{4}-\d{2}-\d{2})\.typ$',
      ).firstMatch(home.workspace.note!)![1]!,
      '${now.year}-${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}',
    };
    home.workspace.index = VaultIndex(
      notesByPath: {
        for (final day in days)
          'audio/$day.typ': NoteRef(
            id: 'daily-audio-$day',
            path: 'audio/$day.typ',
            title: 'Daily audio',
            kind: 'audio',
            date: day,
            outgoingLinks: const [],
          ),
      },
      backlinksByTarget: const {},
    );
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final incoming = find.byKey(const ValueKey('today-dock-incoming'));
    expect(incoming, findsOneWidget);
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(1);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(incoming, findsOneWidget);
    expect(find.byType(ScreenshotStrip), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('swiping the date title steps the journal a day', (tester) async {
    final home = await _mountToday(tester, const Size(360, 800));
    final start = home.workspace.note!;
    final day = RegExp(r'(\d{4})-(\d{2})-(\d{2})\.typ$').firstMatch(start)!;
    final next = DateTime(
      int.parse(day[1]!),
      int.parse(day[2]!),
      int.parse(day[3]!) + 1,
    );
    String path(DateTime d) =>
        'daily/${d.year}/${d.month.toString().padLeft(2, '0')}/'
        '${d.year}-${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}.typ';
    await tester.fling(find.byType(JournalHeading), const Offset(-200, 0), 800);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(home.workspace.note, path(next));
    await tester.fling(
      find.byType(CompactDateTitle),
      const Offset(200, 0),
      800,
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(home.workspace.note, start);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the day title does not jump between Today and another day', (
    tester,
  ) async {
    final home = await _mountToday(tester, const Size(360, 800));
    final title = find.byType(CompactDateTitle);
    final today = tester.getRect(
      find.descendant(of: find.byType(AppBar), matching: find.text('Journal')),
    );
    expect(find.byTooltip('Previous day'), findsNothing);
    expect(find.byTooltip('Next day'), findsNothing);
    await _prepareSearchResult(home);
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
    expect(find.byType(BackButton), findsOneWidget);
    expect(tester.getRect(title).left, closeTo(today.left, 1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a past day opened from Search has a readable title on a phone', (
    tester,
  ) async {
    final home = await _mountToday(tester, const Size(370, 890));
    await _prepareSearchResult(home);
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
    final home = await _mountToday(tester, const Size(1100, 800));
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
    final home = await _mountToday(tester, const Size(400, 800));
    await _prepareSearchResult(home);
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

  testWidgets('macOS rail destinations have no back arrow', (tester) async {
    await _mountToday(tester, const Size(1100, 800));
    for (final destination in [0, 2]) {
      tester
          .widget<NavigationRail>(find.byType(NavigationRail))
          .onDestinationSelected!(barIndex(destination));
      await tester.pumpAndSettle();
      expect(find.byType(BackButton), findsNothing);
    }
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  for (final origin in [0, 2]) {
    testWidgets('Graph system back restores destination $origin', (
      tester,
    ) async {
      final home = await _mountToday(tester, const Size(400, 800));
      final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
      if (origin != 0) {
        nav.onDestinationSelected!(barIndex(origin));
        await tester.pumpAndSettle();
      }
      final originalMode = home.mode;
      nav.onDestinationSelected!(3);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Graph').last);
      await tester.pumpAndSettle();
      expect(home.mode, 'graph');
      final hadBackArrow = find.byType(BackButton).evaluate().isNotEmpty;
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(home.mode, originalMode);
      expect(hadBackArrow, isTrue);
      expect(home.primaryDestination, origin);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final view in ['Read', 'Preview', 'Source', 'Split']) {
    testWidgets('$view system back restores editor', (tester) async {
      final home = await _mountToday(tester, const Size(400, 800));
      await tester.tap(find.byTooltip('Read or edit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(view).last);
      await tester.pumpAndSettle();
      expect(home.mode, view.toLowerCase());
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(home.mode, 'normal');
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('More closes to its origin on system back', (tester) async {
    final home = await _mountToday(tester, const Size(400, 800));
    final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    nav.onDestinationSelected!(1);
    await tester.pumpAndSettle();
    nav.onDestinationSelected!(3);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(home.mode, 'library');
    expect(home.primaryDestination, 2);
    await tester.pumpWidget(const SizedBox());
  });

  for (final kind in ['note', 'paper']) {
    testWidgets('a $kind with links to it keeps its editor when the keyboard '
        'comes', (tester) async {
      final home = await _mountToday(tester, const Size(400, 800));
      const path = 'notes/current.typ';
      home.workspace.index = VaultIndex(
        notesByPath: {
          path: NoteRef(
            id: 'current',
            path: path,
            title: 'Current',
            kind: kind,
            outgoingLinks: const [],
          ),
          'notes/ana.typ': const NoteRef(
            id: 'ana',
            path: 'notes/ana.typ',
            title: 'Ana',
            outgoingLinks: ['current'],
          ),
        },
        backlinksByTarget: const {
          path: ['notes/ana.typ'],
        },
      );
      await home.workspace.vault.storage.writeText('notes/ana.typ', 'x');
      home.workspace.notifyListeners();
      unawaited(
        home.openReferenceForTesting('#tylog.ref-note("current")[Current]'),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LinkedReferences), findsOneWidget);
      final field = find.byKey(const Key('rich-journal-editor'));
      await tester.tap(field);
      await tester.pump();
      final editor = tester.state(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      // The keyboard slides in: the panel makes way, the editor stays.
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(find.byType(LinkedReferences), findsNothing);
      expect(
        tester.state(
          find.descendant(of: field, matching: find.byType(EditableText)),
        ),
        same(editor),
      );
      expect(tester.testTextInput.hasAnyClients, isTrue);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Linked pages shows a back arrow and closes on system back', (
    tester,
  ) async {
    final home = await _mountToday(tester, const Size(400, 800));
    await tester.tap(find.byTooltip('Page actions'));
    await tester.pumpAndSettle();
    // The Journal's day is kept: no Delete here.
    expect(find.text('Share as PDF'), findsOneWidget);
    expect(find.text('Delete page…'), findsNothing);
    await tester.tap(find.text('Linked pages'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Linked pages'), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Linked pages'), findsNothing);
    expect(home.primaryDestination, 0);

    // A link opens its page: the list goes, or the page stays hidden.
    const day = 'daily/2026/10/2026-10-14.typ';
    await home.workspace.vault.storage.writeText('notes/ana.typ', 'Hello');
    home.workspace.index = VaultIndex(
      notesByPath: {
        for (final (id, path, links) in [
          ('day', day, ['ana']),
          ('ana', 'notes/ana.typ', <String>[]),
        ])
          path: NoteRef(id: id, path: path, title: id, outgoingLinks: links),
      },
      backlinksByTarget: const {},
    );
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Page actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Linked pages'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'ana'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Linked pages'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('nested Split returns to Source before the editor', (
    tester,
  ) async {
    final home = await _mountToday(tester, const Size(400, 800));
    for (final view in ['Source', 'Split']) {
      await tester.tap(find.byTooltip('Read or edit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(view).last);
      await tester.pumpAndSettle();
    }
    home.sourceController.text = 'Edited source';
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(home.mode, 'source');
    expect(home.sourceController.text, 'Edited source');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(home.mode, 'normal');
    expect(home.richController.text, contains('Edited source'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Sync dashboard has an arrow and pops on system back', (
    tester,
  ) async {
    await _mountToday(tester, const Size(400, 800));
    final button = tester.widget<SyncIconButton>(find.byType(SyncIconButton));
    button.onPressed();
    await tester.pumpAndSettle();
    expect(find.byType(SyncDashboardScreen), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SyncDashboardScreen), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Library recording appears and opens without restarting', (
    tester,
  ) async {
    final storage = _GatedStorage();
    final home = await _mount(tester, storage);
    home.workspace.index = VaultIndex(notesByPath: {}, backlinksByTarget: {});
    home.mode = 'library';
    home.primaryDestination = 2;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await _selectLibraryTab(tester, 'Audio');
    await tester.tap(find.widgetWithText(FloatingActionButton, 'Record'));
    await tester.pumpAndSettle();
    // Deliver the completed take at the recorder/UI boundary without a mic.
    Navigator.of(tester.element(find.byType(BottomSheet))).pop(
      AudioTake(
        Uint8List.fromList([1, 2, 3]),
        'aac',
        const [1, 2],
        1000,
        DateTime(2026, 10, 16, 12),
      ),
    );
    await tester.pumpAndSettle();
    expect(await storage.exists('notes/Audio 20261016-120000.typ'), isTrue);
    expect(
      await storage.exists('assets/audio/2026/10/20261016-120000.aac'),
      isTrue,
    );
    expect(find.byType(AudioNoteScreen), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Audio 20261016-120000'), findsOneWidget);
    await tester.tap(find.text('Audio 20261016-120000'));
    await tester.pumpAndSettle();
    expect(find.byType(AudioNoteScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a recording whose save fails waits for Try again', (
    tester,
  ) async {
    final storage = _GatedStorage();
    final home = await _mount(tester, storage);
    home.workspace.index = VaultIndex(notesByPath: {}, backlinksByTarget: {});
    home.mode = 'library';
    home.primaryDestination = 2;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await _selectLibraryTab(tester, 'Audio');
    await tester.tap(find.widgetWithText(FloatingActionButton, 'Record'));
    await tester.pumpAndSettle();
    storage.failWrites = true;
    Navigator.of(tester.element(find.byType(BottomSheet))).pop(
      AudioTake(
        Uint8List.fromList([1, 2, 3]),
        'aac',
        const [1, 2],
        1000,
        DateTime(2026, 10, 16, 12),
      ),
    );
    await tester.pumpAndSettle();
    const note = 'notes/Audio 20261016-120000.typ';
    expect(await storage.exists(note), isFalse);
    // Not gone by itself: the sound is only in the app.
    await tester.pump(const Duration(minutes: 1));
    storage.failWrites = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(
      await storage.readText(note),
      contains('assets/audio/2026/10/20261016-120000.aac'),
    );
    expect(find.byType(AudioNoteScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Try again works after another vault and back', (tester) async {
    final storage = _GatedStorage();
    final home = await _mount(tester, storage);
    VaultEntry entry(String id) => VaultEntry(id: id, name: id, path: id);
    home.workspace.entry = entry('first');
    home.workspace.index = VaultIndex(notesByPath: {}, backlinksByTarget: {});
    home.mode = 'library';
    home.primaryDestination = 2;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await _selectLibraryTab(tester, 'Audio');
    await tester.tap(find.widgetWithText(FloatingActionButton, 'Record'));
    await tester.pumpAndSettle();
    storage.failWrites = true;
    Navigator.of(tester.element(find.byType(BottomSheet))).pop(
      AudioTake(
        Uint8List.fromList([1, 2, 3]),
        'aac',
        const [1, 2],
        1000,
        DateTime(2026, 10, 16, 12),
      ),
    );
    await tester.pumpAndSettle();
    storage.failWrites = false;
    const note = 'notes/Audio 20261016-120000.typ';

    final other = _GatedStorage();
    home.workspace.entry = entry('second');
    home.workspace.vault = Vault.withStorage(other);
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('kept and belongs to the other vault'),
      findsOneWidget,
    );
    expect(await other.exists(note), isFalse);
    expect(await storage.exists(note), isFalse);

    // The same vault, opened again.
    home.workspace.entry = entry('first');
    home.workspace.vault = Vault.withStorage(storage);
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(
      await storage.readText(note),
      contains('assets/audio/2026/10/20261016-120000.aac'),
    );
    expect(await other.exists(note), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a recording dropped into a page stays until it is saved', (
    tester,
  ) async {
    final home = await _mountToday(tester, const Size(400, 800));
    final storage = home.workspace.vault.storage as _GatedStorage;
    unawaited(home.insertAudioForTesting() as Future<void>);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record'));
    await tester.pumpAndSettle();
    storage.failWrites = true;
    Navigator.of(tester.element(find.byType(BottomSheet))).pop(
      AudioTake(
        Uint8List.fromList([1, 2, 3]),
        'aac',
        const [1, 2],
        1000,
        DateTime(2026, 10, 16, 12),
      ),
    );
    await tester.pumpAndSettle();
    // After "Saving recording…".
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    storage.failWrites = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(
      await storage.readText('notes/Audio 20261016-120000.typ'),
      contains('assets/audio/2026/10/20261016-120000.aac'),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'landscape uses an icon rail without overflow and switches screens',
    (tester) async {
      final home = await _mountToday(tester, const Size(780, 360));
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
      expect(rail.labelType, NavigationRailLabelType.none);
      expect(rail.destinations, hasLength(4));
      expect(rail.scrollable, isTrue);
      expect(tester.widget<AppBar>(find.byType(AppBar)).toolbarHeight, 48);
      expect(tester.takeException(), isNull);
      rail.onDestinationSelected!(0);
      await tester.pumpAndSettle();
      expect(
        tester
            .getRect(
              find.descendant(
                of: find.byType(AppBar),
                matching: find.text('Journal'),
              ),
            )
            .left,
        closeTo(tester.getRect(find.byType(WorkSurface)).left + 16, 1),
      );
      final library = find.descendant(
        of: find.byType(NavigationRail),
        matching: find.byIcon(AppIcons.library),
      );
      await tester.ensureVisible(library);
      await tester.tap(library);
      await tester.pumpAndSettle();
      expect(home.primaryDestination, 2);
      expect(home.mode, 'library');
      expect(find.widgetWithText(AppBar, 'Library'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('landscape Today shows the dock', (tester) async {
    await _mountToday(tester, const Size(780, 360));
    expect(find.byType(TodayPage), findsOneWidget);
    expect(find.byType(IdeaHubStrip), findsNothing);
    expect(find.byType(ScreenshotStrip), findsNothing);
    expect(tester.getSize(find.byKey(const ValueKey('today-dock'))).height, 0);
    expect(find.byKey(const ValueKey('today-dock-agenda')), findsNothing);
    expect(find.byKey(const ValueKey('today-dock-incoming')), findsNothing);
    expect(find.byKey(const ValueKey('today-dock-refs')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'portrait keeps the bottom navigation with no empty agenda chip',
    (tester) async {
      await _mountToday(tester, const Size(400, 800));
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(tester.widget<AppBar>(find.byType(AppBar)).toolbarHeight, 56);
      expect(find.byType(IdeaHubStrip), findsOneWidget);
      expect(find.byType(ScreenshotStrip), findsNothing);
      expect(find.byKey(const ValueKey('today-dock-agenda')), findsNothing);
      expect(find.text('All tasks →'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final destination in [0, 2, 3]) {
    testWidgets('destination $destination responds before a delayed save', (
      tester,
    ) async {
      final storage = _GatedStorage();
      final home = await _mount(tester, storage);
      home.primaryDestination = destination == 0 ? 2 : 0;
      home.mode = destination == 0 ? 'library' : 'normal';
      _dirty(home);
      home.workspace.notifyListeners();
      await tester.pump();
      final release = Completer<void>();
      storage.writeGate = release.future;
      final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
      nav.onDestinationSelected!(barIndex(destination));
      await tester.pump();
      expect(storage.blockedWrites, greaterThan(0));
      expect(home.primaryDestination, destination);
      expect(home.mode, destination == 2 ? 'library' : 'normal');
      expect(home.workspace.note, 'notes/current.typ');
      expect(home.sourceController.text, 'Unsaved edit');
      if (destination == 3) {
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.widgetWithText(AppBar, 'Search'), findsOneWidget);
        Navigator.of(
          tester.element(find.byType(HomeScreen, skipOffstage: false)),
        ).pop();
      }
      release.complete();
      await tester.pumpAndSettle();
      expect(await storage.readText('notes/current.typ'), 'Unsaved edit');
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a newer tab wins while Today waits for a dirty save', (
    tester,
  ) async {
    final storage = _GatedStorage();
    final home = await _mount(tester, storage);
    home.primaryDestination = 2;
    home.mode = 'library';
    _dirty(home);
    home.workspace.notifyListeners();
    await tester.pump();
    final release = Completer<void>();
    storage.writeGate = release.future;
    final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    nav.onDestinationSelected!(0);
    await tester.pump();
    expect(home.primaryDestination, 0);
    nav.onDestinationSelected!(1);
    await tester.pump();
    expect(home.primaryDestination, 2);
    expect(home.mode, 'library');
    release.complete();
    await tester.pumpAndSettle();
    expect(home.primaryDestination, 2);
    expect(home.mode, 'library');
    expect(home.workspace.note, 'notes/current.typ');
    expect(home.sourceController.text, 'Unsaved edit');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Search opens before presets load and a later tab wins', (
    tester,
  ) async {
    final storage = _GatedStorage();
    final home = await _mount(tester, storage);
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

  testWidgets(
    'entity creation returns its path and metadata during a blocked scan',
    (tester) async {
      final storage = _GatedStorage();
      final home = await _mount(tester, storage);
      final release = Completer<void>();
      storage.listGate = release.future;
      final Future<void> scan = home.workspace.rebuildIndex();
      await tester.pump();
      NoteRef? result;
      var completed = false;
      final Future<NoteRef?> creation = home.createEntityForTesting();
      creation.then((value) {
        result = value;
        completed = true;
      });
      await tester.pumpAndSettle();
      await tester.enterText(_entityField('Name'), 'Ada');
      await tester.enterText(_entityKeyedField('entity-kind'), 'person');
      await tester.pump();
      await tester.ensureVisible(_entityField('Aliases, comma-separated'));
      await tester.enterText(
        _entityField('Aliases, comma-separated'),
        'Countess',
      );
      await tester.ensureVisible(_entityKeyedField('entity-field-email'));
      await tester.enterText(
        _entityKeyedField('entity-field-email'),
        'ada@example.test',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await tester.pumpAndSettle();
      expect(completed, isTrue);
      expect(result?.path, 'notes/Ada.typ');
      expect(result?.kind, 'person');
      expect(result?.aliases, ['Countess']);
      expect(result?.properties['email'], 'ada@example.test');
      expect(home.workspace.rebuilding, isTrue);
      release.complete();
      await tester.pumpAndSettle();
      await scan;
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('entity kind controls optional fields and stores shown values', (
    tester,
  ) async {
    final home = await _mount(tester, _GatedStorage());
    final creation = home.createEntityForTesting();
    await tester.pumpAndSettle();
    await _selectEntityKind(tester, 'place');
    expect(find.byKey(const ValueKey('entity-field-address')), findsOneWidget);
    expect(find.byKey(const ValueKey('entity-field-link')), findsOneWidget);
    expect(find.byKey(const ValueKey('entity-field-email')), findsNothing);
    await tester.enterText(_entityField('Name'), 'Lisbon');
    await tester.enterText(
      _entityKeyedField('entity-field-address'),
      'Portugal',
    );
    await tester.enterText(
      _entityKeyedField('entity-field-link'),
      'https://example.test/lisbon',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    final result = await creation;
    expect(result?.kind, 'place');
    expect(result?.properties['address'], 'Portugal');
    expect(result?.properties['link'], 'https://example.test/lisbon');
    expect(result?.properties.containsKey('email'), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('kind registry fields drive the New person or place dialog', (
    tester,
  ) async {
    final home = await _mount(tester, _GatedStorage());
    kindRegistry.value = {
      'boat': {
        'icon': 'category',
        'label': 'Boat',
        'fields': ['hull', 'port'],
      },
    };
    addTearDown(() => kindRegistry.value = const {});
    final creation = home.createEntityForTesting();
    await tester.pumpAndSettle();
    await tester.enterText(_entityField('Name'), 'Gaivota');
    await tester.enterText(_entityKeyedField('entity-kind'), 'boat');
    await tester.pump();
    expect(find.byKey(const ValueKey('entity-field-link')), findsNothing);
    await tester.enterText(_entityKeyedField('entity-field-hull'), 'wood');
    await tester.enterText(_entityKeyedField('entity-field-port'), 'Tomar');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    final result = await creation;
    expect(result?.kind, 'boat');
    expect(result?.properties['hull'], 'wood');
    expect(result?.properties['port'], 'Tomar');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('entity creation accepts a new kind and shows person email', (
    tester,
  ) async {
    final home = await _mount(tester, _GatedStorage());
    final creation = home.createEntityForTesting();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('entity-field-link')), findsOneWidget);
    await tester.enterText(_entityField('Name'), 'The Club');
    await tester.enterText(_entityKeyedField('entity-kind'), 'club');
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    expect((await creation)?.kind, 'club');
    await tester.pumpWidget(const SizedBox());

    final personHome = await _mount(tester, _GatedStorage());
    final personCreation = personHome.createEntityForTesting();
    await tester.pumpAndSettle();
    await tester.enterText(_entityKeyedField('entity-kind'), 'person');
    await tester.pump();
    expect(find.byKey(const ValueKey('entity-field-email')), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await personCreation, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('More has the rows of the extensions in their places (CON.9)', (
    tester,
  ) async {
    final home = await _mountToday(tester, const Size(400, 1400));
    Future<List<String>> rows() async {
      await tester.tap(mainPlace('More'));
      await tester.pumpAndSettle();
      return [
        for (final tile in tester.widgetList<AppTile>(find.byType(AppTile)))
          tile.title,
      ];
    }

    expect(await rows(), [
      'Graph',
      'Review',
      'Processing',
      'Digitisation',
      'News desk',
      'Channels',
      'Family tree',
      'Flashcards',
      'Your year',
      'Vaults',
      'Settings',
    ]);

    await tester.tap(find.text('Flashcards'));
    await tester.pumpAndSettle();
    expect(find.byType(FlashcardsScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.runAsync(
      () => home.workspace.setExtensionEnabled('news', false),
    );
    await tester.pumpAndSettle();
    expect(
      await rows(),
      allOf(contains('Flashcards'), isNot(contains('News desk'))),
    );
  });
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

class _GatedStorage extends VaultStorage {
  final Map<String, Uint8List> _files = {};
  final Set<String> _directories = {''};

  bool failWrites = false;
  Future<void>? writeGate;
  Future<void>? readGate;
  Future<void>? listGate;
  String? gatedReadPath;
  int blockedWrites = 0;
  int blockedReads = 0;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (path == 'notes/current.typ' && writeGate != null) {
      blockedWrites++;
      await writeGate;
    }
    if (failWrites && path.endsWith('.typ')) {
      throw const FileSystemException('injected write failure');
    }
    _files[path] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    if (path == gatedReadPath && readGate != null) {
      blockedReads++;
      await readGate;
    }
    return _files[path]!;
  }

  @override
  Future<bool> exists(String path) async =>
      _files.containsKey(path) || _directories.contains(path);

  @override
  Future<void> createDirectory(String path) async => _directories.add(path);

  @override
  Future<void> delete(String path) async => _files.remove(path);

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final bytes = _files[path];
    if (bytes == null) return null;
    return VaultStorageEntry(
      path: path,
      isDirectory: false,
      size: bytes.length,
      modified: DateTime.utc(2026, 7, 14),
    );
  }

  @override
  Future<String> hash(String path) async =>
      sha256.convert(_files[path]!).toString();

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    if (recursive && listGate != null) await listGate;
    final prefix = path.isEmpty ? '' : '$path/';
    bool included(String candidate) =>
        candidate.startsWith(prefix) &&
        candidate != path &&
        (recursive || !candidate.substring(prefix.length).contains('/'));
    return [
      for (final directory in _directories)
        if (included(directory))
          VaultStorageEntry(path: directory, isDirectory: true),
      for (final entry in _files.entries)
        if (included(entry.key))
          VaultStorageEntry(
            path: entry.key,
            isDirectory: false,
            size: entry.value.length,
            modified: DateTime.utc(2026, 7, 14),
          ),
    ];
  }
}

final class _PicturePicker extends FilePickerPlatform {
  _PicturePicker([this.file]);

  final PlatformFile? file;
  final picture = _Picture();
  FileType? requested;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    requested = type;
    return [file ?? picture];
  }
}

final class _Picture extends PlatformFile {
  final bytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  );
  @override
  String get name => 'River map.png';
  @override
  Uri get uri => Uri.parse('content://pictures/river');
  @override
  XFile get xFile => XFile.fromData(bytes, name: name);
  @override
  int lengthSync() => bytes.length;
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> readAsBytes() async => bytes;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}

final class _Clippings extends PlatformFile {
  _Clippings(this.text);
  String text;
  Uint8List get _bytes => utf8.encode(text);
  @override
  String get name => 'My Clippings.txt';
  @override
  Uri get uri => Uri.parse('content://documents/clippings');
  @override
  XFile get xFile => XFile.fromData(_bytes, name: name);
  @override
  int lengthSync() => _bytes.length;
  @override
  Future<int> length() async => _bytes.length;
  @override
  Future<Uint8List> readAsBytes() async => _bytes;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(_bytes);
}

/// Made-up text, written with pandoc and Calibre.
final class _Book extends PlatformFile {
  Uint8List bytes = File(
    'packages/anthorum_core/test/fixtures/books/made-up.azw3',
  ).readAsBytesSync();
  @override
  String get name => 'made-up.azw3';
  @override
  Uri get uri => Uri.parse('content://documents/made-up');
  @override
  XFile get xFile => XFile.fromData(bytes, name: name);
  @override
  int lengthSync() => bytes.length;
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> readAsBytes() async => bytes;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}
