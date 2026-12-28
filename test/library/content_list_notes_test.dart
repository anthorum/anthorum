import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum_ui/table/content_list.dart';
import 'package:anthorum_ui/ds/app_section.dart';
import 'package:anthorum/widgets/entity_tree.dart';
import 'package:anthorum/widgets/note_list.dart';
import 'package:anthorum_core/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

NoteRef _note(
  String title,
  String kind, {
  List<String> partOf = const [],
  Map<String, Object?> properties = const {},
}) => NoteRef(
  id: title,
  path: 'notes/$title.typ',
  title: title,
  kind: kind,
  partOf: partOf,
  properties: properties,
  outgoingLinks: const [],
);

void main() {
  final notes = [
    _note(
      'Ana',
      'person',
      partOf: const ['Proj'],
      properties: const {'pictures': 'assets/ana.png'},
    ),
    _note('Memo', 'note'),
    _note('Proj', 'project'),
  ];
  late Map<String, String> prefs;
  late List<String> reads;

  Widget list({
    bool searchOpen = false,
    Future<Set<String>> Function(String)? searchPaths,
  }) => MaterialApp(
    home: Scaffold(
      body: NoteList(
        index: VaultIndex(
          notesByPath: {for (final note in notes) note.path: note},
          backlinksByTarget: const {},
        ),
        favoriteIds: const ['Memo'],
        recentPaths: const [],
        indexing: false,
        onOpenPath: (_) {},
        shelfPrefs: Map.of(prefs),
        onShelfPrefsChanged: prefs.addAll,
        onOpenKindTable: null,
        imageResolver: (path) async {
          reads.add(path);
          return Uint8List.fromList(_png);
        },
        searchOpen: searchOpen,
        searchPaths: searchPaths,
      ),
    ),
  );

  setUp(() {
    prefs = {};
    reads = [];
  });

  Future<void> pick(WidgetTester tester, String layout) async {
    await tester.tap(find.byKey(const Key('list-layout')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(layout).last);
    await tester.pumpAndSettle();
  }

  testWidgets('a person has a picture in cards and in the table', (
    tester,
  ) async {
    await tester.pumpWidget(list());
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    await tester.pumpWidget(list());
    await tester.pumpAndSettle();
    expect(reads, ['assets/ana.png']);

    await pick(tester, 'Table');
    expect(find.byKey(const Key('list-cards')), findsNothing);
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('kind and shelf chips narrow the list', (tester) async {
    await tester.pumpWidget(list());
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'People · 1'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'People · 1'));
    await tester.pumpAndSettle();
    expect(find.text('Ana'), findsOneWidget);
    expect(find.text('Memo'), findsNothing);

    await tester.ensureVisible(
      find.widgetWithText(ChoiceChip, 'Favorites · 1'),
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Favorites · 1'));
    await tester.pumpAndSettle();
    expect(find.text('Memo'), findsOneWidget);
    expect(find.text('Ana'), findsNothing);
  });

  testWidgets('the tree layout is kept and restored', (tester) async {
    await tester.pumpWidget(list());
    await tester.pumpAndSettle();
    await pick(tester, 'Tree');
    expect(find.byType(EntityTree), findsOneWidget);
    expect(prefs[listViewPref('notes')], contains('"tree":true'));

    await tester.tap(find.byKey(const Key('database-chip-all')));
    await tester.pumpAndSettle();
    expect(find.byType(EntityTree), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(list());
    await tester.pumpAndSettle();
    expect(find.byType(EntityTree), findsOneWidget);
  });

  testWidgets('a tree kept by the old toggle stays a tree', (tester) async {
    prefs = {'notes.view': 'tree'};
    await tester.pumpWidget(list());
    await tester.pumpAndSettle();
    expect(find.byType(EntityTree), findsOneWidget);
  });

  testWidgets('grouping by Kind shows headings with counts', (tester) async {
    await tester.pumpWidget(list());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('list-display')));
    await tester.pumpAndSettle();
    final group = find.textContaining('Group by');
    await tester.ensureVisible(group);
    await tester.tap(group);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kind').last);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byType(AppSectionHeader), findsNWidgets(3));
    expect(
      tester
          .widgetList<AppSectionHeader>(find.byType(AppSectionHeader))
          .map((header) => (header.title, header.count)),
      [('Pages', 1), ('People', 1), ('Projects', 1)],
    );
  });

  testWidgets('a name and a text hit both find a note', (tester) async {
    await tester.pumpWidget(
      list(
        searchOpen: true,
        searchPaths: (query) async =>
            query == 'zebra' ? {'notes/Memo.typ'} : <String>{},
      ),
    );
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('notes-search'));
    await tester.enterText(field, 'ana');
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(find.widgetWithText(ContentCard, 'Ana'), findsOneWidget);
    expect(find.widgetWithText(ContentCard, 'Memo'), findsNothing);

    await tester.enterText(field, 'zebra');
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(find.widgetWithText(ContentCard, 'Memo'), findsOneWidget);
    expect(find.widgetWithText(ContentCard, 'Ana'), findsNothing);
  });
}
