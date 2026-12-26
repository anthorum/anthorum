import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/table/list_shell.dart';
import 'package:anthorum/widgets/screenshot_list.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/table.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/temp_dir.dart';

const _shot = NoteRef(
  id: 'shot-0123456789abcdef',
  path: 'screenshots/2026/10/shot-0123456789abcdef.typ',
  title: 'Saved screen',
  kind: 'screenshot',
  date: '2026-10-04',
  outgoingLinks: [],
  properties: {'status': 'inbox', 'source_app': 'Browser'},
  modifiedMillis: 2000,
);
const _other = NoteRef(
  id: 'shot-fedcba9876543210',
  path: 'screenshots/2026/09/shot-fedcba9876543210.typ',
  title: 'Other screen',
  kind: 'screenshot',
  outgoingLinks: [],
  modifiedMillis: 1000,
);

Widget _list({
  Map<String, String> prefs = const {},
  ValueChanged<Map<String, String>>? onPrefs,
  List<String>? statuses,
  VaultStorage? storage,
}) => MaterialApp(
  home: Scaffold(
    body: ScreenshotList(
      notes: const [_other, _shot],
      onReadPath: (_) {},
      onSetReadStatus: (note, status) async =>
          statuses?.add('${note.id}:$status'),
      onSetRelevance: (_, _) async {},
      onDelete: (_) async {},
      prefs: prefs,
      onPrefsChanged: onPrefs,
      storage: storage,
    ),
  ),
);

final _asTable = {
  'list.screenshots.view': jsonEncode(
    const DatabaseView(
      id: 'all',
      name: 'All',
      layout: ViewLayout.table,
    ).toJson(),
  ),
};

Finder _picture(NoteRef note) =>
    find.byKey(ValueKey('screenshot-picture-${note.path}'));

void _wide(WidgetTester tester) {
  tester.view.physicalSize = const Size(1600, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('the table shows a picture in every row', (tester) async {
    _wide(tester);
    await tester.pumpWidget(_list(prefs: _asTable));
    await tester.pumpAndSettle();

    expect(_picture(_shot), findsOneWidget);
    expect(_picture(_other), findsOneWidget);
    expect(
      tester.getTopLeft(_picture(_shot)).dy,
      lessThan(tester.getTopLeft(_picture(_other)).dy),
      reason: 'newest first',
    );
  });

  testWidgets('a table row and a card offer the same actions', (tester) async {
    _wide(tester);
    List<String> offered() => [
      for (final tile in tester.widgetList<ListTile>(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(ListTile),
        ),
      ))
        (tile.title! as Text).data!,
    ];
    await tester.pumpWidget(_list());
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(ValueKey(_shot.path)));
    await tester.pumpAndSettle();
    final onCard = offered();
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_list(prefs: _asTable));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Saved screen'));
    await tester.pumpAndSettle();

    expect(offered(), onCard);
    expect(onCard, containsAll(['Open', 'Acted', 'High']));
    expect(onCard, contains('Delete screenshot…'));
    expect(find.byType(ListActionsButton), findsNothing);
  });

  testWidgets('a status edited in the table is written to the note', (
    tester,
  ) async {
    _wide(tester);
    final statuses = <String>[];
    await tester.pumpWidget(_list(prefs: _asTable, statuses: statuses));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Inbox').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kept').last);
    await tester.pumpAndSettle();

    expect(statuses, hasLength(1));
    expect(statuses.single, endsWith(':kept'));
  });

  testWidgets('the layout is reported and restored', (tester) async {
    _wide(tester);
    var kept = <String, String>{};
    await tester.pumpWidget(_list(onPrefs: (next) => kept = next));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('list-layout')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Table'));
    await tester.pumpAndSettle();
    expect(_picture(_shot), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_list(prefs: kept));
    await tester.pumpAndSettle();
    expect(_picture(_shot), findsOneWidget);
    expect(find.byKey(ValueKey(_shot.path)), findsNothing);
  });

  testWidgets('a saved view is a chip above the list', (tester) async {
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('list-views'),
    ))!;
    addTearDown(() => deleteTempDir(dir));
    final storage = LocalVaultStorage(dir);
    await tester.runAsync(() async {
      await storage.createDirectory('_system/databases');
      await storage.writeText(
        '_system/databases/list-screenshots.views.json',
        const DatabaseViews([
          DatabaseView(id: 'all', name: 'All'),
          DatabaseView(id: 'v1', name: 'By app', group: 'app'),
        ]).canonicalJson,
      );
    });

    await tester.pumpWidget(_list(storage: storage));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const Key('database-chip-v1')));
    await tester.pumpAndSettle();

    expect(find.text('Browser · 1'), findsOneWidget);
  });
}
