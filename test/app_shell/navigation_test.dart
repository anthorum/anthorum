// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/entry_visibility.dart';
import 'package:anthorum/database/note_persistence.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/page_header.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum_ui/table/database_screen.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/idea_hub.dart';
import 'package:anthorum/widgets/linked_references.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum/widgets/screenshot_strip.dart';
import 'package:anthorum/widgets/screenshot_view.dart';
import 'package:anthorum/widgets/sync_dashboard.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:anthorum/widgets/journal_feed.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum_flashcards/src/flashcards_screen.dart';
import '../support/main_places.dart';
import '../support/notifications.dart';
import 'support/mobile_home.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();
  const places = ['Journal', 'Library', 'Search', 'More'];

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

    testWidgets('Back returns to the place and to the table before', (
      tester,
    ) async {
      final home = await _mountEntityDatabase(tester);
      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(0);
      await tester.pumpAndSettle();
      await home.openEntityKindTableForTesting('person');
      await tester.pumpAndSettle();
      expect(home.primaryDestination, 2);
      await tester.tap(find.byKey(const Key('record-card-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open page'));
      await tester.pumpAndSettle();
      await home.openEntityKindTableForTesting('project');
      await tester.pumpAndSettle();
      expect(find.textContaining('· 1'), findsWidgets);
      await back();
      expect(home.mode, isNot('database'));
      await back();
      expect(home.mode, 'database');
      expect(_openDatabase, findsOneWidget);
      expect(find.textContaining('· 2'), findsWidgets);
      await back();
      expect(home.primaryDestination, 0);
      expect(find.byType(JournalFeed), findsOneWidget);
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

  testWidgets('screenshot notes open in ScreenshotView until edited', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(400, 800));
    final storage = home.workspace.vault.storage as GatedStorage;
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

  testWidgets('the bar has four places, the app opens on the Journal', (
    tester,
  ) async {
    await mountToday(tester, const Size(400, 800));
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
    await mountToday(tester, const Size(1440, 900));
    final nav = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect([for (final d in nav.destinations) (d.label as Text).data], places);
    expect(nav.selectedIndex, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the calendar in the Library fits a 360 dp phone', (
    tester,
  ) async {
    await mountToday(tester, const Size(360, 800));
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(barIndex(2));
    await tester.pumpAndSettle();
    await selectLibraryTab(tester, 'Calendar');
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

  testWidgets('Library Notes leave room to scroll the last row above New', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(400, 800));
    final storage = home.workspace.vault.storage as GatedStorage;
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
    });
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(startup: emptyStartup, databaseOpener: () async => db),
      ),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.entry = const VaultEntry(
      id: 'a24',
      name: 'A24',
      path: '/a24',
    );
    home.workspace.vault = Vault.withStorage(GatedStorage());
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

  for (final destination in [0, 2]) {
    testWidgets('note editor system back restores list $destination', (
      tester,
    ) async {
      final home = await mountToday(tester, const Size(400, 800));
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(barIndex(destination));
      await tester.pumpAndSettle();
      if (destination == 2) {
        await selectLibraryTab(tester, 'Tasks');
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
    final home = await mountToday(tester, const Size(400, 800));
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(1);
    await tester.pumpAndSettle();
    await selectLibraryTab(tester, 'Articles');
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

  testWidgets('macOS rail destinations have no back arrow', (tester) async {
    await mountToday(tester, const Size(1100, 800));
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
      final home = await mountToday(tester, const Size(400, 800));
      final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
      if (origin != 0) {
        nav.onDestinationSelected!(barIndex(origin));
        await tester.pumpAndSettle();
      }
      // Graph shows once pages link to each other.
      await _linkPages(tester, home);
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
      final home = await mountToday(tester, const Size(400, 800));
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
    final home = await mountToday(tester, const Size(400, 800));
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
      final home = await mountToday(tester, const Size(400, 800));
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
    final home = await mountToday(tester, const Size(400, 800));
    await _linkPages(tester, home);
    await tester.tap(find.byTooltip('Page actions'));
    await tester.pumpAndSettle();
    // The Journal's day is kept: no Delete here.
    expect(find.text('Send this page as PDF'), findsOneWidget);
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
    final home = await mountToday(tester, const Size(400, 800));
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
    await mountToday(tester, const Size(400, 800));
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

  testWidgets(
    'landscape uses an icon rail without overflow and switches screens',
    (tester) async {
      final home = await mountToday(tester, const Size(780, 360));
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

  testWidgets(
    'portrait keeps the bottom navigation with no empty agenda chip',
    (tester) async {
      await mountToday(tester, const Size(400, 800));
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(tester.widget<AppBar>(find.byType(AppBar)).toolbarHeight, 56);
      expect(find.byType(IdeaHubStrip), findsOneWidget);
      // Nothing above the text goes when the keyboard comes: it would jump.
      final text = find.byKey(const Key('rich-journal-editor'));
      final top = tester.getTopLeft(text).dy;
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(find.byType(IdeaHubStrip), findsOneWidget);
      expect(tester.getTopLeft(text).dy, top);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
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
      final storage = GatedStorage();
      final home = await mount(tester, storage);
      home.primaryDestination = destination == 0 ? 2 : 0;
      home.mode = destination == 0 ? 'library' : 'normal';
      dirty(home);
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

  testWidgets('More has the rows of the extensions in their places (CON.9)', (
    tester,
  ) async {
    entryDay = () => DateTime(2026, 12, 28);
    addTearDown(() => entryDay = DateTime.now);
    final home = await mountToday(tester, const Size(400, 1400));
    await _linkPages(tester, home);
    Future<List<String>> rows() async {
      await tester.tap(mainPlace('More'));
      await tester.pumpAndSettle();
      return [
        for (final tile in tester.widgetList<AppTile>(find.byType(AppTile)))
          tile.title,
      ];
    }

    expect(await rows(), [
      'Incoming',
      'Share with someone',
      'Help',
      'Graph',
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

/// A link to the open page, so that Graph and Linked pages have something.
Future<void> _linkPages(WidgetTester tester, dynamic home) async {
  final path = home.workspace.note as String;
  home.workspace.index = VaultIndex(
    notesByPath: {
      path: NoteRef(id: 'open', path: path, title: 'Open', outgoingLinks: []),
    },
    backlinksByTarget: {
      path: ['notes/ana.typ'],
    },
  );
  home.workspace.notifyListeners();
  await tester.pumpAndSettle();
}

Future<dynamic> _mountEntityDatabase(WidgetTester tester) async {
  final home = await mountToday(tester, const Size(400, 800));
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
  final storage = home.workspace.vault.storage as GatedStorage;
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

/// A database opened over the Library, not one of the Library's own lists.
final _openDatabase = find.byWidgetPredicate(
  (widget) => widget is DatabaseScreen && widget.list == null,
);
