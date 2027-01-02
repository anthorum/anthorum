import 'dart:convert';
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:anthorum_core/anthorum_core.dart' show starterTemplateMain;
import 'package:anthorum_core/models.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/article_jobs.dart';
import 'package:file_picker/file_picker.dart';
import 'package:cross_file/cross_file.dart';
import 'package:anthorum/widgets/audio_sheets.dart';
import 'package:anthorum/widgets/audio_note_screen.dart';
import 'package:anthorum/widgets/outside_reader.dart';
import '../support/main_places.dart';
import '../support/notifications.dart';
import 'support/mobile_home.dart';

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  // A device without a folder for spare recordings; the recorder asks for it.
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  setUp(
    () => TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => null),
  );

  testWidgets('Library New creates a note page', (tester) async {
    final home = await mountToday(tester, const Size(400, 800));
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
      await (home.workspace.vault.storage as GatedStorage).exists(
        'notes/Created from Library.typ',
      ),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Library menu follows Research and remembers the chosen kind', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(360, 800));
    Future<void> go(int destination) async {
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(barIndex(destination));
      await tester.pumpAndSettle();
    }

    await go(2);
    await selectLibraryTab(tester, 'Recordings');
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
    expect(find.widgetWithText(TextButton, 'Recordings'), findsOneWidget);
    // Pages, Tasks and Calendar are on the screen; what the vault has none of
    // waits under More, and the chosen kind stays in the row.
    for (final research in [true, false]) {
      if (!research) {
        home.workspace.enabledExtensions.value = <String>{};
        home.workspace.notifyListeners();
        await tester.pumpAndSettle();
      }
      for (final label in ['Pages', 'Tasks', 'Calendar', 'Recordings']) {
        expect(
          find.byKey(ValueKey('library-kind-$label')),
          findsOneWidget,
          reason: label,
        );
      }
      await tester.tap(find.byKey(const Key('kind-menu')));
      await tester.pumpAndSettle();
      final items = tester
          .widgetList<MenuItemButton>(find.byType(MenuItemButton))
          .toList();
      expect(items.map((item) => (item.child as Text).data), [
        if (research) 'Articles',
        'Screenshots',
        'Boards',
      ]);
      for (final item in items) {
        expect(item.leadingIcon, isA<Icon>());
      }
      await tester.tapAt(const Offset(1, 500));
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
      final home = await mountToday(tester, const Size(400, 800));
      final storage = home.workspace.vault.storage as GatedStorage;
      tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .onDestinationSelected!(barIndex(2));
      await tester.pumpAndSettle();
      await selectLibraryTab(tester, kind);
      await tester.tap(find.widgetWithText(FloatingActionButton, label));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('library-add-text')), value);
      await tester.pump();
      await tester.tap(
        find.widgetWithText(FilledButton, kind == 'Articles' ? 'Save' : 'Add'),
      );
      await tester.pumpAndSettle();
      if (kind == 'Articles') {
        final job = SharedArticle.parse(value)!.path;
        expect(await storage.exists(job), isTrue);
        // Asked for again: it says how that one stands.
        for (final (status, said) in [
          ('queued', 'This link waits in Incoming already'),
          ('done', 'This link is saved already'),
        ]) {
          await storage.writeText(job, jsonEncode({'status': status}));
          ScaffoldMessenger.of(
            tester.element(find.byType(NavigationBar)),
          ).clearSnackBars();
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(FloatingActionButton, label));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('library-add-text')),
            value,
          );
          await tester.pump();
          await tester.tap(find.widgetWithText(FilledButton, 'Save'));
          await tester.pumpAndSettle();
          expect(find.text(said), findsOneWidget);
        }
      } else {
        final paths = storage.files.keys.where(
          (path) =>
              path.endsWith('.typ') &&
              (kind != 'Tasks' || path.startsWith('daily/')),
        );
        expect(
          paths.map((path) => utf8.decode(storage.files[path]!)),
          contains(contains(value)),
        );
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a new task shows before the scan that finds it', (tester) async {
    final home = await mountToday(tester, const Size(400, 800));
    home.workspace.index = VaultIndex(
      notesByPath: {},
      backlinksByTarget: {},
      tasks: [],
    );
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(barIndex(2));
    await tester.pumpAndSettle();
    await selectLibraryTab(tester, 'Tasks');
    final storage = home.workspace.vault.storage as GatedStorage;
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
    final home = await mountToday(tester, const Size(360, 800));
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(barIndex(2));
    await tester.pumpAndSettle();
    await selectLibraryTab(tester, 'Screenshots');
    await tester.tap(find.widgetWithText(FloatingActionButton, 'Import'));
    await tester.pumpAndSettle();
    expect(picker.requested, FileType.image);
    final storage = home.workspace.vault.storage as GatedStorage;
    final page = storage.files.keys.singleWhere(
      (path) => path.startsWith('screenshots/') && path.endsWith('.typ'),
    );
    final source = await storage.readText(page);
    expect(source, contains('kind: "screenshot"'));
    expect(source, contains('River map'));
    final asset = storage.files.keys.singleWhere(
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
    final home = await mountToday(tester, const Size(400, 1400));
    final storage = home.workspace.vault.storage as GatedStorage;
    await home.workspace.setExtensionEnabled('highlights', true);
    await tester.pumpAndSettle();

    Future<void> import() async {
      await tester.tap(mainPlace('More'));
      await tester.pumpAndSettle();
      for (final row in ['Settings', 'Extensions', 'Books and PDFs']) {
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
    expect(storage.files.keys, isNot(contains('notes/Tides.typ')));
    await confirm();
    var page = await storage.readText('notes/Tides.typ');
    expect(page, contains('kind: "book"'));
    expect(page, contains('[The lamp was lit.]'));
    final today = [
      for (final path in storage.files.keys)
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
      find.text(
        'My Clippings.txt is damaged or is not an export of highlights',
      ),
      findsOneWidget,
    );
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('New document says that the list of documents is damaged', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(400, 1400));
    final storage = home.workspace.vault.storage as GatedStorage;
    home.workspace.enabledExtensions.value = {'research'};
    await storage.createDirectory('templates');
    await storage.createDirectory('templates/essay');
    await storage.writeText(
      'templates/essay/template.json',
      '{"name": "Essay", "main": "main.typ"}',
    );
    await storage.writeText('templates/essay/main.typ', '= Essay\n');
    await storage.writeText('_system/settings/typst-projects.json', '{broken');
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    nav.onDestinationSelected!(1);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-new')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New document'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Essay'));
    await tester.pumpAndSettle();
    ScaffoldMessenger.of(
      tester.element(find.byType(NavigationBar)),
    ).clearSnackBars();
    await tester.tap(find.byType(FilledButton).last);
    await tester.pumpAndSettle();
    expect(find.text('Start again'), findsOneWidget);
    expect(
      await storage.readText('_system/settings/typst-projects.json'),
      '{broken',
    );
    await tester.pumpAndSettle(const Duration(seconds: 11));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('New document adds a first template and uses it', (tester) async {
    final home = await mountToday(tester, const Size(400, 1400));
    final storage = home.workspace.vault.storage as GatedStorage;
    home.workspace.enabledExtensions.value = {'research'};
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    nav.onDestinationSelected!(1);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-new')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New document'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a template'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Simple report'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton).last);
    await tester.pumpAndSettle();
    expect(
      await storage.readText('projects/simple-report/main.typ'),
      starterTemplateMain,
    );
    await tester.pumpAndSettle(const Duration(seconds: 11));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Books and PDFs: a book becomes a page with its chapters', (
    tester,
  ) async {
    final original = FilePickerPlatform.instance;
    final file = _Book();
    FilePickerPlatform.instance = _PicturePicker(file);
    addTearDown(() => FilePickerPlatform.instance = original);
    final home = await mountToday(tester, const Size(400, 1400));
    final storage = home.workspace.vault.storage as GatedStorage;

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

    // In a new vault, with every extension off and Settings not opened.
    home.workspace.enabledExtensions.value = <String>{};
    // One that can take in the new pages.
    home.workspace.index = VaultIndex(notesByPath: {}, backlinksByTarget: {});
    home.vaultRegistry = VaultRegistry(
      File('${Directory.systemTemp.path}/no-such-vaults.json'),
      [const VaultEntry(id: 'mine', name: 'My notes', path: '/nowhere')],
      'mine',
    );
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();

    Future<void> read() async {
      await openNew();
      await tester.tap(find.text('Book or PDF'));
      await until(() => shows(find.textContaining('Not saved yet')));
    }

    Future<void> back() async {
      Navigator.of(tester.element(find.byType(OutsideReaderScreen))).pop();
      await tester.pump(const Duration(seconds: 1));
    }

    bool ofBook(String path) => path.contains('Made-up Book');
    final before = storage.files.keys.toSet();
    await read();
    expect(find.text('Keep in My notes'), findsOneWidget);
    // Reading writes nothing.
    expect(storage.files.keys.toSet(), before);

    await tester.tap(find.byKey(const ValueKey('outside-turn')));
    await until(() => shows(find.byKey(const ValueKey('book-import-confirm'))));
    expect(find.text('Import “The Made-up Book: a test”?'), findsOneWidget);
    expect(find.text('2 pages in “My notes” with 1 picture.'), findsOneWidget);
    // Nothing is written before the answer.
    expect(storage.files.keys.where(ofBook), isEmpty);
    expect(home.workspace.enabledExtensions.value, isEmpty);

    // A failed write is said in plain words, and turning again goes on.
    storage.failWrites = true;
    await tester.tap(find.byKey(const ValueKey('book-import-confirm')));
    await until(() => shows(find.textContaining('Import it again to go on')));
    expect(find.textContaining('FileSystemException'), findsNothing);
    storage.failWrites = false;
    await until(() => !shows(find.byType(SnackBar)));
    await tester.tap(find.byKey(const ValueKey('outside-turn')));
    await until(() => shows(find.byKey(const ValueKey('book-import-confirm'))));
    await tester.tap(find.byKey(const ValueKey('book-import-confirm')));
    // It leaves the reader for the book's page.
    await until(() => home.sourceController.text.contains('== Chapters'));
    await tester.pumpAndSettle();
    final paths = storage.files.keys.where(ofBook).toList()..sort();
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
      storage.files.keys,
      contains(matches(RegExp(r'^assets/books/book-\w+/picture-1\.png$'))),
    );

    // The same book again, turned into pages again, opens its page.
    await until(
      () => home.workspace.index?.notes.any((it) => it.kind == 'book') ?? false,
    );
    // Its page brings the extension; nobody switched it on.
    await until(() => home.workspace.shows(Surface.bookHighlights));
    expect(home.workspace.enabledExtensions.value, contains('books'));
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await read();
    await tester.tap(find.byKey(const ValueKey('outside-turn')));
    await until(() => shows(find.textContaining('is in your pages already')));
    expect(storage.files.keys.where(ofBook), hasLength(4));

    // A damaged file says so, and offers nothing.
    file.bytes = Uint8List.fromList(utf8.encode('Not a book'));
    // The page may still load a picture, so nothing settles here.
    await until(() => !shows(find.byType(SnackBar)));
    await openNew();
    await tester.tap(find.text('Book or PDF'));
    await until(() => shows(find.textContaining('can\'t be opened')));
    expect(find.byKey(const ValueKey('outside-bar')), findsNothing);
    expect(storage.files.keys.where(ofBook), hasLength(4));
    await back();
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a person or place needs a name and a kind', (tester) async {
    await mountToday(tester, const Size(400, 800));
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(1);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('library-new')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New person or place'));
    await tester.pumpAndSettle();
    bool ready() =>
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Create'))
            .onPressed !=
        null;
    expect(ready(), isFalse);
    await tester.enterText(_entityField('Name'), 'Ana');
    await tester.pump();
    expect(ready(), isFalse);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('entity-kind')),
        matching: find.byType(EditableText),
      ),
      'person',
    );
    await tester.pump();
    expect(ready(), isTrue);
    await tester.enterText(_entityField('Name'), ' ');
    await tester.pump();
    expect(ready(), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Boards creates a whiteboard and keeps GitHub and Notes', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(400, 800));
    tester
        .widget<NavigationBar>(find.byType(NavigationBar))
        .onDestinationSelected!(barIndex(2));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('library-more')), findsNothing);
    await tester.tap(find.widgetWithText(FloatingActionButton, 'New'));
    await tester.pumpAndSettle();
    final entries = find.byWidgetPredicate((w) => w is PopupMenuItem);
    for (final label in ['New page', 'New person or place']) {
      expect(
        find.descendant(of: entries, matching: find.text(label)),
        findsOneWidget,
      );
    }
    await tester.tapAt(const Offset(1, 1));
    await tester.pumpAndSettle();
    await selectLibraryTab(tester, 'Boards');
    await tester.tap(find.byKey(const ValueKey('library-more')));
    await tester.pumpAndSettle();
    expect(find.text('New GitHub project board'), findsOneWidget);
    await tester.tapAt(const Offset(1, 1));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(FloatingActionButton, 'New whiteboard'),
    );
    await tester.pumpAndSettle();
    final storage = home.workspace.vault.storage as GatedStorage;
    expect(
      storage.files.keys.where((p) => p.endsWith('.board.json')),
      hasLength(1),
    );
    expect(find.text('Whiteboard'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Library New is hidden outside the Library and with keyboard', (
    tester,
  ) async {
    final home = await mountToday(tester, const Size(400, 800));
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

  testWidgets('create a person from an unresolved reference label', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final storage = GatedStorage();
    final home = await mount(tester, storage);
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
    final home = await mountToday(tester, const Size(1100, 800));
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
      final home = await mountToday(tester, const Size(1100, 800));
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

  testWidgets('Library recording appears and opens without restarting', (
    tester,
  ) async {
    final storage = GatedStorage();
    final home = await mount(tester, storage);
    home.workspace.index = VaultIndex(notesByPath: {}, backlinksByTarget: {});
    home.mode = 'library';
    home.primaryDestination = 2;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await selectLibraryTab(tester, 'Recordings');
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
    final storage = GatedStorage();
    final home = await mount(tester, storage);
    home.workspace.index = VaultIndex(notesByPath: {}, backlinksByTarget: {});
    home.mode = 'library';
    home.primaryDestination = 2;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await selectLibraryTab(tester, 'Recordings');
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
    // Its page does not come over what the person does by now.
    expect(find.byType(AudioNoteScreen), findsNothing);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(AudioNoteScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Try again works after another vault and back', (tester) async {
    final storage = GatedStorage();
    final home = await mount(tester, storage);
    VaultEntry entry(String id) => VaultEntry(id: id, name: id, path: id);
    home.workspace.entry = entry('first');
    home.workspace.index = VaultIndex(notesByPath: {}, backlinksByTarget: {});
    home.mode = 'library';
    home.primaryDestination = 2;
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await selectLibraryTab(tester, 'Recordings');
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

    final other = GatedStorage();
    home.workspace.entry = entry('second');
    home.workspace.vault = Vault.withStorage(other);
    home.workspace.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('kept and belongs to the other box'),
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
    final home = await mountToday(tester, const Size(400, 800));
    final storage = home.workspace.vault.storage as GatedStorage;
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
    'entity creation returns its path and metadata during a blocked scan',
    (tester) async {
      final storage = GatedStorage();
      final home = await mount(tester, storage);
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
    final home = await mount(tester, GatedStorage());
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
    final home = await mount(tester, GatedStorage());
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
    final home = await mount(tester, GatedStorage());
    final creation = home.createEntityForTesting();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('entity-field-link')), findsOneWidget);
    await tester.enterText(_entityField('Name'), 'The Club');
    await tester.enterText(_entityKeyedField('entity-kind'), 'club');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    expect((await creation)?.kind, 'club');
    await tester.pumpWidget(const SizedBox());

    final personHome = await mount(tester, GatedStorage());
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
