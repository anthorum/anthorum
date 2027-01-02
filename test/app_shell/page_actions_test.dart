import 'dart:async';
import 'dart:convert';
import 'dart:io';
// ignore_for_file: depend_on_referenced_packages

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/kind_registry.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/entry_visibility.dart';
import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/extensions.dart';
import 'package:anthorum/main.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show Mount, MountSource, ShareSpaceRecord, buildRepoMap;
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/vault_storage.dart';
import 'package:anthorum/widgets/work_surface.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum/favorites.dart';
import 'package:anthorum_ui/ds/app_tile.dart';
import 'package:anthorum/widgets/idea_hub.dart';
import '../support/memory_vault.dart';
import '../support/open_menu.dart';
import '../support/notifications.dart';
import '../support/settle.dart';
import 'support/home.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  testWidgets('extension note is locked and shows its mount name', (
    tester,
  ) async {
    final root = await tester.runAsync(
      () => Directory.systemTemp.createTemp('extension-widget'),
    );
    addTearDown(() => root!.delete(recursive: true));
    final file = File('${root!.path}/reference.typ');
    await tester.runAsync(() => file.writeAsString('External text'));
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: emptyStartup)),
    );
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(LocalVaultStorage(root));
    home.workspace.mounts = [
      Mount(
        id: 'ref',
        name: 'Reference',
        source: MountSource(kind: 'folder', path: root.path),
        push: false,
      ),
    ];
    home.workspace.replaceNote('ext/ref/reference.typ', 'External text');
    home.sourceController.text = 'External text';
    home.richController.loadSource('External text');
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pump();
    expect(find.text('extension · Reference'), findsOneWidget);
    final field = find.byKey(const Key('rich-journal-editor'));
    expect(tester.widget<TextField>(field).readOnly, isTrue);
    await tester.tap(field);
    await tester.enterText(field, 'Changed');
    await tester.pump(const Duration(milliseconds: 500));
    expect(home.workspace.dirty, isFalse);
    expect(await tester.runAsync(() => file.readAsString()), 'External text');

    // A page somebody shared is no extension.
    home.workspace.shareSpace = const ShareSpaceRecord(
      id: 's',
      name: 'Garden',
      owner: 'Ann',
      ownerId: 'a',
      version: 1,
      builtAt: '',
      files: {'ext/ref/reference.typ': ''},
    );
    home.workspace.notifyListeners();
    await tester.pump();
    expect(find.text('shared by Ann · read-only'), findsOneWidget);
  });

  testWidgets('a clipped GitHub page offers its repo map', (tester) async {
    final root = await tester.runAsync(
      () => Directory.systemTemp.createTemp('repo-map-strip'),
    );
    addTearDown(() => root!.delete(recursive: true));
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: emptyStartup)),
    );
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(LocalVaultStorage(root!));
    // Repo maps belong to the Developer extension (CX.3).
    home.workspace.enabledExtensions.value = {'dev'};
    const source =
        '#show: tylog.note.with(id: "clip", title: "Demo PR", kind: "article", '
        'properties: ("url": "https://github.com/me/demo/pull/7",))\n\nText\n';
    const path = 'articles/Demo PR.typ';
    home.workspace.index = VaultIndex(
      notesByPath: {path: scanNote(path, source)},
      backlinksByTarget: const {},
    );
    home.workspace.replaceNote(path, source);
    home.sourceController.text = source;
    home.richController.loadSource(source);
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pump();
    expect(find.text('Repo map · me/demo'), findsOneWidget);
    await tester.tap(find.byKey(const Key('note-repo-map')));
    // The saved map is read from disk before the page opens.
    await settleUntil(
      tester,
      () => find.text('Map this repository').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.text('Map this repository'), findsOneWidget);
    expect(find.text('Demo PR'), findsWidgets);
  }, skip: repoMapParts.isEmpty);

  testWidgets('a note naming files of a mapped repo links to them', (
    tester,
  ) async {
    final root = await tester.runAsync(
      () => Directory.systemTemp.createTemp('repo-map-named'),
    );
    addTearDown(() => root!.delete(recursive: true));
    final map = buildRepoMap(
      {
        'packages/anthorum_core/lib/src/repo_map.dart': utf8.encode(
          'class RepoMap {}\n',
        ),
        'docs/mcp.md': utf8.encode('# MCP\n'),
      },
      repo: 'berlogabob/TypstSeq',
      commit: 'c1',
    );
    await tester.runAsync(() async {
      final file = File(
        '${root!.path}/_system/derived/repo-map@1/berlogabob__TypstSeq.json',
      );
      await file.create(recursive: true);
      await file.writeAsString(map.encode());
    });
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: emptyStartup)),
    );
    await tester.pump();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = Vault.withStorage(LocalVaultStorage(root!));
    // Repo maps belong to the Developer extension (CX.3).
    home.workspace.enabledExtensions.value = {'dev'};
    const source =
        '#show: tylog.note.with(id: "plan", title: "Atlas plan", kind: "note")\n\n'
        'Read `lib/src/repo_map.dart:12` and docs/mcp.md first.\n';
    const path = 'notes/Atlas plan.typ';
    home.workspace.index = VaultIndex(
      notesByPath: {path: scanNote(path, source)},
      backlinksByTarget: const {},
    );
    home.workspace.replaceNote(path, source);
    home.sourceController.text = source;
    home.richController.loadSource(source);
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pump();
    // The vault's path index loads off the first build.
    final strip = find.text('Names 2 files in berlogabob/TypstSeq');
    await settleUntil(tester, () => strip.evaluate().isNotEmpty);
    expect(find.text('Names 2 files in berlogabob/TypstSeq'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('note-named-files-berlogabob/TypstSeq')),
    );
    final section = find.text('Files this page names');
    await settleUntil(tester, () => section.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(section, findsOneWidget);
    expect(
      find.text('packages/anthorum_core/lib/src/repo_map.dart'),
      findsWidgets,
    );
  }, skip: repoMapParts.isEmpty);

  testWidgets('note chip long press opens Rename dialog', (tester) async {
    final storage = MemoryVault();
    final vault = Vault.withStorage(storage);
    await tester.runAsync(() async {
      await vault.ensureCreated();
      await vault.page('проаерка', id: 'stable');
      await storage.writeText(
        'notes/ref.typ',
        '#import "/_system/tylog.typ" as tylog\n#tylog.ref-note("проаерка")[проаерка]',
      );
    });
    final index = await tester.runAsync(() => scanVaultStorage(storage));
    await tester.pumpWidget(
      const MaterialApp(home: HomeScreen(startup: emptyStartup)),
    );
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    home.workspace.vault = vault;
    home.workspace.index = index;
    home.workspace.linkResolver = LinkResolver(index!.notes);
    home.workspace.replaceNote(
      'notes/ref.typ',
      await storage.readText('notes/ref.typ'),
    );
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.longPress(find.text('проаерка').last);
    await tester.pumpAndSettle();
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Edit Typst'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
    expect(home.workspace.note, 'notes/ref.typ');
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    expect(find.text('Rename page'), findsOneWidget);
    final field = tester.widget<TextField>(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
    );
    expect(field.controller!.text, 'проаерка');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'More has no page actions; the open page and the Library have theirs',
    (tester) async {
      final (_, home) = await mountTaskTimers(tester);
      await _showOpenPage(tester, home);
      await tester.tap(find.text('More').last);
      await tester.pumpAndSettle();
      List<String> tiles() => [
        for (final t in tester.widgetList<AppTile>(find.byType(AppTile)))
          t.title,
      ];
      // Everything the app asks or reports is in Incoming.
      // Graph waits for a link between pages, Your year for December.
      final year = [if (showsYearRecap(entryDay())) 'Your year'];
      expect(tiles(), [
        'Incoming',
        'Share with someone',
        'Help',
        ...year,
        'Boxes',
        'Settings',
      ]);
      final divider = find.descendant(
        of: find.byType(AppSheet),
        matching: find.byType(Divider),
      );
      expect(divider, findsNWidgets(year.isEmpty ? 1 : 2));
      expect(
        tester.getTopLeft(divider.last).dy,
        inInclusiveRange(
          tester.getTopLeft(find.widgetWithText(AppTile, 'Help')).dy,
          tester.getTopLeft(find.widgetWithText(AppTile, 'Boxes')).dy,
        ),
      );
      for (final label in [
        'New page',
        'New person or place',
        'New document',
        'Add to favorites',
        'Linked pages',
        'Context',
        'Send this page as PDF',
        'Delete page…',
        'Audio',
        'Maintenance',
        'Rebuild index',
        'Relink box',
        'Search by meaning',
        'Insert formatting',
        'Split',
        'Split editor',
      ]) {
        expect(
          find.descendant(
            of: find.byType(AppSheet),
            matching: find.text(label),
          ),
          findsNothing,
        );
      }
      Navigator.of(tester.element(find.byType(AppSheet))).pop();
      await tester.pumpAndSettle();

      // With extensions: their entries stand between Help and Vaults.
      home.workspace.enabledExtensions.value = {
        'ai',
        'scan',
        'news',
        'family',
        'research',
        'flashcards',
      };
      await tester.pumpAndSettle();
      await tester.tap(find.text('More').last);
      await tester.pumpAndSettle();
      expect(tiles(), [
        'Incoming',
        'Share with someone',
        'Help',
        'Scans',
        'News desk',
        'Channels',
        'Family tree',
        'Flashcards',
        ...year,
        'Boxes',
        'Settings',
      ]);
      Navigator.of(tester.element(find.byType(AppSheet))).pop();
      await tester.pumpAndSettle();

      List<String> menu() => openMenuLabels(tester);
      // The page: a star in its app bar, the rest in the ⋮ next to it.
      expect(find.byTooltip('Add to favorites'), findsOneWidget);
      await tester.tap(find.byTooltip('Page actions'));
      await tester.pumpAndSettle();
      expect(menu(), [
        'Send this page as PDF',
        'Older versions',
        'Delete page…',
      ]);
      await tester.tapAt(const Offset(200, 500));
      await tester.pumpAndSettle();

      // Making something new: the Library's button.
      await tester.tap(find.text('Library'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Page actions'), findsNothing);
      if (find.byKey(const Key('kind-menu')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const Key('kind-menu')));
      }
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('library-kind-Pages')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('library-new')));
      await tester.pumpAndSettle();

      expect(menu(), [
        'New page',
        'New person or place',
        'Task',
        'Trip or project',
        'New document',
        'Book or PDF',
      ]);
      await tester.tap(find.text('New person or place'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(AlertDialog, 'New person or place'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
    tags: 'extension',
  );

  testWidgets('the star in the app bar adds and removes a favorite', (
    tester,
  ) async {
    final (storage, home) = await mountTaskTimers(tester);
    await _showOpenPage(tester, home);
    await tester.tap(find.byTooltip('Add to favorites'));
    await tester.pumpAndSettle();
    expect(find.text('Added to favorites'), findsOneWidget);
    expect(find.byIcon(Icons.star), findsOneWidget);
    expect(await FavoritesStore(storage).load(), hasLength(1));
    await tester.tap(find.byTooltip('Remove from favorites'));
    await tester.pumpAndSettle();
    expect(await FavoritesStore(storage).load(), isEmpty);
    expect(find.byTooltip('Add to favorites'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a star that a sync brought shows while the box stays open', (
    tester,
  ) async {
    final (storage, home) = await mountTaskTimers(tester);
    await _showOpenPage(tester, home);
    await tester.tap(find.byTooltip('Add to favorites'));
    await tester.pumpAndSettle();
    await FavoritesStore(storage).save(const []);
    home.workspace
      ..favoritesRevision += 1
      ..notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Add to favorites'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('Delete page… is offered for regular pages only (AU.4)', () {
    bool can(String path) => canDeletePage(scanNote(path, ''));
    expect(can('notes/a.typ'), isTrue);
    expect(can('projects/tylog/plan.typ'), isTrue);
    expect(can('daily/2026/12/2026-12-10.typ'), isFalse);
    expect(can('projects/thesis/t.typ'), isFalse);
    expect(can('articles/a.typ'), isFalse);
    expect(can('screenshots/s.typ'), isFalse);
    expect(can('_system/theme.typ'), isFalse);
    expect(can('notes/data.csv'), isFalse);
  });

  testWidgets('⋮ › Delete page… removes the open page after a confirm', (
    tester,
  ) async {
    final (storage, home) = await mountTaskTimers(tester);
    await _showOpenPage(tester, home);
    await tester.tap(find.byTooltip('Page actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete page…'));
    await tester.pumpAndSettle();
    expect(find.text('Delete page?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settleUntilAsync(
      tester,
      () async => !await storage.exists('notes/a.typ'),
    );
    await tester.pumpAndSettle();
    expect(await tester.runAsync(() => storage.exists('notes/a.typ')), isFalse);
    expect(await tester.runAsync(() => storage.exists('notes/b.typ')), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('New person or place writes the chosen kind icon to kinds.json', (
    tester,
  ) async {
    final previous = kindRegistry.value;
    addTearDown(() => kindRegistry.value = previous);
    kindRegistry.value = {};
    final (storage, home) = await mountTaskTimers(tester);
    final created = home.createEntityForTesting();
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Name'),
      'Research lab',
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('entity-kind')),
        matching: find.byType(TextField),
      ),
      'lab',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextField, 'Name'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('kind-icon-science')));
    await tester.tap(find.byKey(const ValueKey('kind-icon-science')));
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    await created;
    expect(jsonDecode(await storage.readText(kindsSyncPath)), {
      'lab': {'icon': 'science', 'label': 'lab'},
    });
    expect(iconForKind('lab'), Icons.science_outlined);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no page actions when no note is open', (tester) async {
    await tester.pumpWidget(const AnthorumApp());
    await tester.pumpAndSettle();
    expect(find.byTooltip('Page actions'), findsNothing);
    expect(find.byTooltip('Add to favorites'), findsNothing);
    await tester.tap(find.byType(NavigationDestination).last);
    await tester.pumpAndSettle();
    expect(
      tester.widgetList<AppTile>(find.byType(AppTile)).map((t) => t.title),
      ['Share with someone', 'Help', 'Boxes', 'Settings'],
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Idea controls appear only on idea notes', (tester) async {
    final (_, home) = await mountTaskTimers(tester);
    final notes = [
      for (final kind in ['note', 'person', 'project', 'idea'])
        NoteRef(
          id: kind,
          path: 'notes/$kind.typ',
          title: kind,
          kind: kind,
          outgoingLinks: const [],
        ),
    ];
    home.workspace.index = VaultIndex(
      notesByPath: {for (final note in notes) note.path: note},
      backlinksByTarget: const {},
    );
    home.mode = 'normal';
    for (final note in notes) {
      home.workspace.replaceNote(note.path, 'Prose');
      await tester.pumpAndSettle();
      expect(
        find.byType(IdeaProperties),
        note.kind == 'idea' ? findsOneWidget : findsNothing,
      );
      expect(find.byType(AnthorumRichEditor), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('new page opens before a gated refresh and deduplicates taps', (
    tester,
  ) async {
    final storage = GatedScanStorage();
    final vault = Vault.withStorage(storage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = vault;
    controller.replaceNote('notes/current.typ', 'Current note');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();

    final releaseScan = Completer<void>();
    storage.listGate = releaseScan.future;
    storage.gateNextList = true;
    var page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onCreateNote('note');
    page.onCreateNote('note');
    await tester.pump();
    expect(find.text('New page'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Created');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pump();
    expect(controller.note, 'notes/Created.typ');
    expect(controller.source, contains('Created'));
    expect(storage.listCalls, greaterThanOrEqualTo(1));
    releaseScan.complete();
    await tester.pumpAndSettle();
    expect(await storage.exists('notes/Created.typ'), isTrue);
    expect(find.text('New page'), findsNothing);
  });

  testWidgets('closing Choose template makes no page', (tester) async {
    final storage = MemoryVault();
    await storage.writeText('_system/templates/plan.typ', '= Plan');
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = Vault.withStorage(storage);
    controller.replaceNote('notes/current.typ', 'Current note');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();
    Future<void> step() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> ask() async {
      final page = tester.widget<LibraryView>(find.byType(LibraryView));
      page.onCreateNote('note');
      await step();
      await tester.enterText(find.byType(TextField).last, 'Trip');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await step();
      expect(find.text('Choose template'), findsOneWidget);
    }

    await ask();
    await tester.tapAt(const Offset(5, 5));
    await step();
    expect(await storage.exists('notes/Trip.typ'), isFalse);
    await ask();
    await tester.tap(find.text('Blank page'));
    await step();
    expect(await storage.exists('notes/Trip.typ'), isTrue);
  });

  testWidgets('new page save failure preserves the original buffer', (
    tester,
  ) async {
    final storage = MemoryVault();
    await storage.writeText('notes/current.typ', 'Current note');
    final vault = Vault.withStorage(storage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = vault;
    controller.replaceNote('notes/current.typ', 'Current note');
    home.sourceController.text = 'Unsaved current edit';
    controller.edit('Unsaved current edit');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();
    storage.failNotes = true;
    final page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onCreateNote('note');
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, 'Should not create');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pump();
    expect(controller.note, 'notes/current.typ');
    expect(controller.source, 'Unsaved current edit');
    expect(controller.dirty, isTrue);
    expect(await storage.exists('notes/Should not create.typ'), isFalse);
    expect(find.text('Retry Save'), findsOneWidget);
  });

  testWidgets('stale new page request cannot create after vault switch', (
    tester,
  ) async {
    final oldStorage = MemoryVault();
    final newStorage = MemoryVault();
    await newStorage.writeText('notes/b.typ', 'New box note');
    final oldVault = Vault.withStorage(oldStorage);
    final newVault = Vault.withStorage(newStorage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = oldVault;
    controller.replaceNote('notes/current.typ', 'Current note');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();
    final page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onCreateNote('note');
    await tester.pump();
    expect(find.text('New page'), findsOneWidget);
    controller.vault = newVault;
    page.onOpenPath('notes/b.typ');
    await tester.pump();
    final dialogField = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(dialogField, 'Stale page');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pump();
    expect(await oldStorage.exists('notes/Stale page.typ'), isFalse);
    expect(controller.note, 'notes/b.typ');
    expect(controller.source, 'New box note');
  });

  testWidgets('new page creation error is visible and retryable', (
    tester,
  ) async {
    final storage = MemoryVault();
    final vault = Vault.withStorage(storage);
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
    final dynamic home = tester.state(find.byType(HomeScreen));
    final controller = home.workspace;
    controller.vault = vault;
    controller.replaceNote('notes/current.typ', 'Current note');
    home.mode = 'library';
    controller.notifyListeners();
    await tester.pump();
    storage.failNotes = true;
    var page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onCreateNote('note');
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, 'Retry me');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pump();
    expect(find.textContaining('Could not make the page'), findsOneWidget);
    storage.failNotes = false;
    page = tester.widget<LibraryView>(find.byType(LibraryView));
    page.onCreateNote('note');
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, 'Created after retry');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pump();
    expect(controller.note, 'notes/Created after retry.typ');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'entity page adds and removes parent ids without changing the body',
    (tester) async {
      final storage = MemoryVault();
      await tester.runAsync(() => Vault.withStorage(storage).ensureCreated());
      const body = '\n\n= Keep this\nBody with #emph[markup].\n';
      const source =
          '#import "/_system/tylog.typ" as tylog\n'
          '#show: tylog.note.with(id: "ada", title: "Ada", kind: "person", '
          'properties: (custom: (1, 2), part_of: ("lab",)))$body';
      await storage.writeText('notes/a.typ', source);
      await storage.writeText(
        'notes/lab.typ',
        '#show: tylog.note.with(id: "lab", title: "Lab", kind: "organization")',
      );
      await storage.writeText(
        'notes/uni.typ',
        '#show: tylog.note.with(id: "uni", title: "University", kind: "place")',
      );
      final (_, home) = await mountTaskTimers(tester, existing: storage);
      home.mode = 'normal';
      home.primaryDestination = 0;
      home.workspace.notifyListeners();
      await tester.pumpAndSettle();
      expect(
        (home.workspace.index as VaultIndex).notes.map((note) => note.title),
        contains('University'),
      );
      await tester.tap(find.byTooltip('Add parent'));
      await tester.pumpAndSettle();
      expect(find.text('New person or place'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('University'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('University').last);
      await tester.pumpAndSettle();
      final added = home.sourceController.text as String;
      expect(
        added,
        source.replaceFirst(
          'part_of: ("lab",)',
          '"part_of": ("[[lab|Lab]]", "[[uni|University]]",)',
        ),
      );
      await tester.longPress(find.text('Lab'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from Part of'));
      await tester.pumpAndSettle();
      expect(
        home.sourceController.text,
        source.replaceFirst(
          'part_of: ("lab",)',
          '"part_of": ("[[uni|University]]",)',
        ),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('entity editor occupies at least half a short window', (
    tester,
  ) async {
    final storage = MemoryVault();
    await tester.runAsync(() => Vault.withStorage(storage).ensureCreated());
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "ada", title: "Ada", kind: "person")\n\nBody',
    );
    final (_, home) = await mountTaskTimers(tester, existing: storage);
    await tester.binding.setSurfaceSize(const Size(800, 632));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final editor = find.byKey(const Key('rich-journal-editor'));
    // W67.B-27 added a one-line "Mark public" hint (13 dp) under the header.
    expect(tester.getSize(editor).height, greaterThanOrEqualTo(300));
    final editorRect = tester.getRect(editor);
    await tester.tap(find.text('0 inside'));
    await tester.pumpAndSettle();
    expect(tester.getRect(editor), editorRect);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('entity page text keeps the screen; references open from Mentioned', (
    tester,
  ) async {
    final storage = MemoryVault();
    await tester.runAsync(() => Vault.withStorage(storage).ensureCreated());
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "ada", title: "Ada", kind: "person", aliases: ("A",), properties: (email: "a@x.pt", role: "prof",))\n\nBody',
    );
    for (var i = 0; i < 12; i++) {
      await storage.writeText(
        'notes/r$i.typ',
        '#import "/_system/tylog.typ" as tylog\n#show: tylog.note.with(id: "r$i", title: "Ref $i")\n\nmet #tylog.ref-note("ada")[Ada] today, a long line of text $i\n',
      );
    }
    final (_, home) = await mountTaskTimers(tester, existing: storage);
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    home.mode = 'normal';
    home.primaryDestination = 0;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    // Entity page (EP.1-EP.5): title and kind in the app bar, no fixed
    // references panel; the Mentioned chip opens them in a sheet, so the
    // page text keeps most of the screen.
    expect(find.byKey(const Key('entity-app-bar-title')), findsOneWidget);
    expect(find.textContaining('Pages that link here'), findsNothing);
    final editor = find.byKey(const Key('rich-journal-editor'));
    expect(tester.getSize(editor).height, greaterThanOrEqualTo(780 * 0.55));
    // The chip row scrolls sideways on one line.
    await tester.ensureVisible(find.byKey(const Key('mentioned-in-count')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mentioned-in-count')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AppSheet),
        matching: find.textContaining('Pages that link here'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}

/// From the Library to the page that is open behind it.
Future<void> _showOpenPage(WidgetTester tester, dynamic home) async {
  expect(find.byTooltip('Page actions'), findsNothing);
  home.mode = 'normal';
  home.workspace.notifyListeners();
  await tester.pumpAndSettle();
}
