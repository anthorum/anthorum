// A build without the Family tree extension (tool/leave_out.py family) opens a
// saved tree as a plain whiteboard and keeps all that is in its file.
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/board_kinds.dart';
import 'package:anthorum/widgets/boards_tab.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/settle.dart';
import '../support/temp_dir.dart';

const _people = [
  NoteRef(
    id: 'dad',
    path: 'people/dad.typ',
    title: 'Bob Hart',
    kind: 'person',
    outgoingLinks: [],
    properties: {'spouse': '[[mom]] married 1980', 'born': '1953'},
  ),
  NoteRef(
    id: 'mom',
    path: 'people/mom.typ',
    title: 'Rose Hart',
    kind: 'person',
    outgoingLinks: [],
    properties: {'sex': 'female'},
  ),
  NoteRef(
    id: 'kid',
    path: 'people/kid.typ',
    title: 'Ann Hart',
    kind: 'person',
    outgoingLinks: [],
    properties: {'parents': '[[dad]], [[mom]]'},
  ),
];

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  late Board tree;
  final index = VaultIndex(
    notesByPath: {for (final n in _people) n.path: n},
    backlinksByTarget: const {},
  );

  setUp(() async {
    final kinds = [...boardKinds];
    boardKinds.clear();
    addTearDown(() => boardKinds.addAll(kinds));
    dir = await Directory.systemTemp.createTemp('plain-tree');
    storage = LocalVaultStorage(dir);
    Directory('${dir.path}/people').createSync();
    for (final n in _people) {
      File('${dir.path}/${n.path}').writeAsStringSync('Words about them\n');
    }
    final family = familyOf('kid', _people);
    tree = Board.fromJson({
      ...familyBoard(family.people, extras: family.extras).toJson(),
      'id': 'family-kid',
      'title': 'Ann Hart family tree',
      'scope': {
        'entity': 'kid',
        'familyLinks': 'links',
        'familyPlaces': 'places',
      },
    });
    await writeBoard(storage, tree);
  });
  tearDown(() => deleteTempDir(dir));

  Map<String, dynamic> file() =>
      jsonDecode(
            File('${dir.path}/${boardPath('family-kid')}').readAsStringSync(),
          )
          as Map<String, dynamic>;

  testWidgets('a saved tree opens, takes a change and keeps the rest', (
    tester,
  ) async {
    expect(isFamilyBoard(tree), isTrue);
    final before = file();
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(board: tree, storage: storage, index: index),
      ),
    );
    await settleUntil(
      tester,
      () => find.text('Words about them').evaluate().isNotEmpty,
    );
    for (final person in _people) {
      expect(find.text(person.title), findsOneWidget);
    }
    expect(find.byKey(const Key('family-layout')), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.drag(
      find.byKey(const ValueKey('board-card-kid')),
      const Offset(40, 30),
    );
    await tester.pump(const Duration(seconds: 1));
    await settleUntil(
      tester,
      () => jsonEncode(file()['cards']) != jsonEncode(before['cards']),
    );
    final after = file();
    expect(after['scope'], before['scope']);
    expect(after['edges'], before['edges']);
    List<Object?> others(Map<String, dynamic> board) => [
      for (final card in board['cards'] as List)
        if ((card as Map)['id'] != 'kid') card,
    ];
    expect(others(after), others(before));
    expect(isFamilyBoard(parseBoard(jsonEncode(after))), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the list of whiteboards has it', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BoardsTab(storage: storage, index: index),
        ),
      ),
    );
    await settleUntil(
      tester,
      () => find.textContaining('Ann Hart').evaluate().isNotEmpty,
    );
    expect(find.textContaining('Ann Hart'), findsOneWidget);
  });
}
