// A trip and a book are one row each, on top, in every layout; the chip shows
// what belongs to the chosen trip; and the Library names its place.

import 'dart:convert';

import 'package:anthorum/p2p/peer_entry.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/library_things.dart';
import 'package:anthorum/widgets/note_list.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_ui/table/content_list.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../app_shell/support/mobile_home.dart';
import '../support/main_places.dart';
import '../support/notifications.dart';

NoteRef _page(
  String title, {
  String kind = 'note',
  List<String> of = const [],
}) => NoteRef(
  id: title,
  path: 'notes/$title.typ',
  title: title,
  kind: kind,
  partOf: of,
  outgoingLinks: const [],
);

final _notes = [
  _page('Trip', kind: 'trip'),
  _page('Manual', kind: 'paper', of: ['Trip']),
  _page('Alps', of: ['Trip']),
  _page('Chapter one', kind: 'chapter', of: ['Manual']),
  _page('Chapter two', kind: 'chapter', of: ['Manual']),
  _page('Aaa garden'),
];

Widget _list({
  bool searchOpen = false,
  Map<String, String> prefs = const {},
  List<NoteRef>? notes,
  ValueChanged<NoteRef?>? onThing,
  List<ListAction> empty = const [],
}) => MaterialApp(
  home: Scaffold(
    body: NoteList(
      index: VaultIndex(
        notesByPath: {for (final note in notes ?? _notes) note.path: note},
        backlinksByTarget: const {},
      ),
      favoriteIds: const [],
      recentPaths: const [],
      indexing: false,
      onOpenPath: (_) {},
      shelfPrefs: Map.of(prefs),
      onShelfPrefsChanged: (_) {},
      onOpenKindTable: null,
      searchOpen: searchOpen,
      onThingChip: onThing,
      emptyActions: empty,
    ),
  ),
);

Future<void> _layout(WidgetTester tester, String layout) async {
  await tester.tap(find.byKey(const Key('list-layout')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(layout).last);
  await tester.pumpAndSettle();
}

double _y(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text).first).dy;

void main() {
  FlutterLocalNotificationsPlatform.instance = NoNotifications();

  for (final layout in ['Cards', 'Table', 'Board', 'Tree']) {
    testWidgets('one row for a trip and a book, then the trip alone: $layout', (
      tester,
    ) async {
      // Wide, so that every column of the board is built.
      await tester.binding.setSurfaceSize(const Size(1600, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      NoteRef? told;
      // A board shows its columns once a field is chosen.
      await tester.pumpWidget(
        _list(
          onThing: (thing) => told = thing,
          prefs: {
            if (layout == 'Board')
              listViewPref('notes'): jsonEncode(
                const DatabaseView(
                  id: 'all',
                  name: 'All',
                  layout: ViewLayout.board,
                  group: 'kind',
                ).toJson(),
              ),
          },
        ),
      );
      await tester.pumpAndSettle();
      if (layout == 'Table' || layout == 'Tree') await _layout(tester, layout);
      // In the tree the trip holds its pages; open it.
      Future<void> open() async {
        if (layout != 'Tree') return;
        await tester.tap(find.byIcon(Icons.expand_more).first);
        await tester.pumpAndSettle();
      }

      expect(find.text('Chapter one'), findsNothing);
      if (layout == 'Tree') expect(find.text('Manual'), findsNothing);
      expect(find.text('Trip'), findsWidgets);
      if (layout == 'Cards' || layout == 'Tree') {
        expect(find.text('Trip · 2 pages'), findsOneWidget);
        await open();
        expect(find.text('Book · 2 chapters'), findsOneWidget);
        expect(_y(tester, 'Manual'), lessThan(_y(tester, 'Aaa garden')));
      }
      expect(find.text('Manual'), findsOneWidget);

      await tester.tap(find.byKey(const Key('thing-chip')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('thing-notes/Trip.typ')));
      await tester.pumpAndSettle();
      expect(told?.id, 'Trip');
      if (layout == 'Tree' && find.text('Alps').evaluate().isEmpty) {
        await open();
      }
      expect(find.text('Alps'), findsOneWidget);
      expect(find.text('Manual'), findsOneWidget);
      expect(find.text('Aaa garden'), findsNothing);

      await tester.tap(find.byKey(const Key('thing-chip')));
      await tester.pumpAndSettle();
      // A second tap on the chosen trip takes the choice away.
      await tester.tap(find.byKey(const ValueKey('thing-notes/Trip.typ')));
      await tester.pumpAndSettle();
      expect(told, isNull);
      expect(find.text('Aaa garden'), findsOneWidget);
    });
  }

  testWidgets('the chapters are inside the book in the tree', (tester) async {
    await tester.pumpWidget(_list());
    await tester.pumpAndSettle();
    await _layout(tester, 'Tree');
    await tester.tap(find.byIcon(Icons.expand_more).first);
    await tester.pumpAndSettle();
    expect(find.text('Chapter one'), findsNothing);
    // The book inside the trip.
    await tester.tap(find.byIcon(Icons.expand_more).last);
    await tester.pumpAndSettle();
    expect(find.text('Chapter one'), findsOneWidget);
  });

  testWidgets('a search of the Library finds a chapter', (tester) async {
    await tester.pumpWidget(_list(searchOpen: true));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('notes-search')),
      'Chapter two',
    );
    await tester.pumpAndSettle();
    expect(find.text('Chapter two'), findsWidgets);
    expect(find.text('Chapter one'), findsNothing);
  });

  testWidgets('a vault with nothing offers the next steps', (tester) async {
    var pressed = '';
    await tester.pumpWidget(
      _list(
        notes: const [],
        empty: [
          for (final label in ['New page', 'Add a file or PDF', 'Add a person'])
            ListAction(label, Icons.add, () => pressed = label),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Nothing here yet'), findsOneWidget);
    await tester.tap(find.text('Add a file or PDF'));
    expect(pressed, 'Add a file or PDF');
    expect(find.text('New page'), findsOneWidget);
    expect(find.text('Add a person'), findsOneWidget);
  });

  testWidgets('the title names the place, who has it, and opens its menu', (
    tester,
  ) async {
    var shared = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            title: LibraryTitle(
              entry: VaultEntry(
                id: 'v',
                name: 'Trip together',
                path: '/nowhere',
                peers: [
                  PeerEntry(
                    nodeId: 'n',
                    name: 'Ana phone',
                    pairedAt: DateTime(2026),
                  ),
                ],
              ),
              actions: () => [
                ListAction('Share', Icons.person_add_alt, () => shared = true),
              ],
            ),
          ),
        ),
      ),
    );
    // Looking who shares a box in a folder reads the disk.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Trip together'), findsOneWidget);
    expect(find.text('Shared with Ana phone'), findsOneWidget);
    await tester.tap(find.byKey(const Key('library-place')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(shared, isTrue);
  });

  testWidgets('the Library is named after its place, has no arrow, and a trip '
      'is made, deleted whole and put back', (tester) async {
    final home = await mountToday(tester, const Size(400, 1000));
    final storage = home.workspace.vault.storage as GatedStorage;
    home.workspace.index = VaultIndex(notesByPath: {}, backlinksByTarget: {});
    await tester.tap(mainPlace('Library'));
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsNothing);
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.text('Library')),
      findsOneWidget,
      reason: 'no vault entry in this harness',
    );

    Future<void> create(String entry, String title, String field) async {
      await tester.tap(find.byKey(const ValueKey('library-new')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byWidgetPredicate((w) => w is PopupMenuItem),
          matching: find.text(entry),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('new-thing-title')), title);
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, field));
      await tester.pumpAndSettle();
    }

    await create('Trip or project', 'Coast', 'Create');
    expect(await storage.readText('notes/Coast.typ'), contains('"trip"'));
    await tester.tap(mainPlace('Library'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('thing-chip')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('thing-chip')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('thing-notes/Coast.typ')));
    await tester.pumpAndSettle();
    expect(find.text('Nothing in Coast yet'), findsOneWidget);
    await create('New page', 'Packing', 'Create');
    final page = await storage.readText('notes/Packing.typ');
    expect(page, contains('part_of'));
    expect(page, contains('Coast'));
    await tester.tap(mainPlace('Library'));
    await tester.pumpAndSettle();
    // A title that is taken opens that page and says what did not happen.
    await create('New page', 'Packing', 'Create');
    expect(find.text('Opened existing page Packing'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await tester.tap(mainPlace('Library'));
    await tester.pumpAndSettle();
    await create('New page', 'Coast', 'Create');
    expect(
      find.text('Opened existing page Coast. It was not added to Coast.'),
      findsOneWidget,
    );
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await tester.tap(mainPlace('Library'));
    await tester.pumpAndSettle();
    expect(find.text('Trip · 1 page'), findsNothing, reason: 'inside the trip');
    await tester.tap(find.byKey(const Key('thing-chip')));
    await tester.pumpAndSettle();
    // A second tap on the chosen trip takes the choice away.
    await tester.tap(find.byKey(const ValueKey('thing-notes/Coast.typ')));
    await tester.pumpAndSettle();
    expect(find.text('Trip · 1 page'), findsOneWidget);

    final before = {
      for (final path in ['notes/Coast.typ', 'notes/Packing.typ'])
        path: await storage.readBytes(path),
    };
    await tester.longPress(find.text('Coast'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete trip'));
    await tester.pumpAndSettle();
    expect(find.text('Delete "Coast"?'), findsOneWidget);
    expect(
      find.textContaining('2 pages will be deleted from "My notes"'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(await storage.exists('notes/Coast.typ'), isFalse);
    expect(await storage.exists('notes/Packing.typ'), isFalse);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    for (final MapEntry(key: path, value: bytes) in before.entries) {
      expect(await storage.readBytes(path), bytes, reason: path);
    }
    await tester.pumpAndSettle(const Duration(seconds: 11));
    await tester.pumpWidget(const SizedBox());
  });
}
