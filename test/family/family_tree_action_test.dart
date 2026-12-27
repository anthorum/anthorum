// frame: w64_person_family_tree
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/entity_header.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/family_tree.dart';
import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('family-tree');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  const dad = NoteRef(
    id: 'dad',
    path: 'people/dad.typ',
    title: 'Lord Byron',
    kind: 'person',
    outgoingLinks: [],
    properties: {'spouse': '[[mom|Annabella Milbanke]]'},
  );
  const mom = NoteRef(
    id: 'mom',
    path: 'people/mom.typ',
    title: 'Annabella Milbanke',
    kind: 'person',
    outgoingLinks: [],
    properties: {'spouse': '[[dad|Lord Byron]]'},
  );
  const kid = NoteRef(
    id: 'kid',
    path: 'people/kid.typ',
    title: 'Ada Lovelace',
    kind: 'person',
    outgoingLinks: [],
    properties: {'parents': '[[dad|Lord Byron]], [[mom|Annabella Milbanke]]'},
  );
  final index = VaultIndex(
    notesByPath: {
      for (final n in [dad, mom, kid]) n.path: n,
    },
    backlinksByTarget: const {},
  );

  Future<List<Board>> tapFamilyTree(
    WidgetTester tester, {
    NoteRef person = kid,
  }) async {
    final opened = <Board>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => EntityHeader(
              note: person,
              onOpenUrl: (_) {},
              extensionActions: familyActions(
                FamilyTestHost(context, storage, index, opened: opened.add),
                person,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('entity-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entity-family-tree')));
    for (var i = 0; i < 100 && opened.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    return opened;
  }

  Future<List<Board>> boards(WidgetTester tester) async =>
      (await tester.runAsync(() async {
        final d = Directory('${dir.path}/boards');
        if (!d.existsSync()) return <Board>[];
        return [
          for (final f in d.listSync().whereType<File>())
            parseBoard(f.readAsStringSync()),
        ];
      }))!;

  testWidgets('Family tree installs the pack and saves a pinned board', (
    tester,
  ) async {
    final opened = await tapFamilyTree(tester);
    final pack = File('${dir.path}/$ontologyDir/family.json');
    expect(pack.existsSync(), isTrue);
    expect(pack.readAsStringSync(), familyPackJson());
    final saved = await boards(tester);
    expect(saved, hasLength(1));
    expect(saved.single.cards.where((c) => c.type == 'person'), hasLength(3));
    // The couple's join, the bar over the children and the child's stop on it.
    expect(saved.single.cards.where((c) => c.type == 'point'), hasLength(3));
    expect(saved.single.scopeEntity, 'kid');
    expect(opened.single.id, saved.single.id);
  });

  testWidgets('an installed family.json is kept as it is', (tester) async {
    await tester.runAsync(() async {
      Directory('${dir.path}/$ontologyDir').createSync(recursive: true);
      File(
        '${dir.path}/$ontologyDir/family.json',
      ).writeAsStringSync('{"mine": true}');
    });
    await tapFamilyTree(tester);
    expect(
      File('${dir.path}/$ontologyDir/family.json').readAsStringSync(),
      '{"mine": true}',
    );
    await tapFamilyTree(tester);
    expect(await boards(tester), hasLength(1));
  });

  testWidgets('the untouched first family.json gains partners', (tester) async {
    await tester.runAsync(() async {
      Directory('${dir.path}/$ontologyDir').createSync(recursive: true);
      File('${dir.path}/$ontologyDir/family.json').writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(kFamilyOntologyV1),
      );
    });
    await tapFamilyTree(tester);
    expect(
      File('${dir.path}/$ontologyDir/family.json').readAsStringSync(),
      familyPackJson(),
    );
  });

  testWidgets('a person in the tree opens their page', (tester) async {
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => EntityHeader(
              note: kid,
              onOpenUrl: (_) {},
              imageResolver: (_) async => null,
              extensionActions: familyActions(
                FamilyTestHost(context, storage, index, onOpenPath: opened.add),
                kid,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('entity-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entity-family-tree')));
    for (
      var i = 0;
      i < 100 && find.text('Lord Byron').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lord Byron'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open selected card'));
    await tester.pumpAndSettle();
    expect(opened, ['people/dad.typ']);
    expect(find.byType(Whiteboard), findsNothing);
  });

  testWidgets(
    'a person gets a picture from the menu, and it opens full screen',
    (tester) async {
      var asked = 0;
      final set = <List<String>>[];
      Future<void> show(
        Map<String, Object?> properties, {
        bool locked = false,
      }) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => EntityHeader(
                note: NoteRef(
                  id: 'kid',
                  path: 'people/kid.typ',
                  title: 'Ada Lovelace',
                  kind: 'person',
                  outgoingLinks: const [],
                  properties: properties,
                ),
                onOpenUrl: (_) {},
                imageResolver: (_) async => null,
                extensionActions: familyActions(
                  FamilyTestHost(context, storage, index),
                  kid,
                ),
                onAddPicture: locked ? null : () => asked++,
                onSetPictures: locked
                    ? null
                    : (pictures) async {
                        set.add(pictures);
                        return true;
                      },
              ),
            ),
          ),
        ),
      );
      await show(const {});
      expect(find.byKey(const Key('entity-picture')), findsNothing);
      await tester.tap(find.byKey(const Key('entity-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add picture'));
      await tester.pumpAndSettle();
      expect(asked, 1);

      await show(const {
        'pictures': 'assets/people/a.png, assets/people/b.png',
      });
      // The pictures are not listed as text among the details.
      expect(find.textContaining('assets/'), findsNothing);
      await tester.tap(find.byKey(const Key('entity-more')));
      await tester.pumpAndSettle();
      expect(find.text('Change picture'), findsOneWidget);
      await tester.tapAt(const Offset(1, 1));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('entity-picture')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Remove picture'));
      await tester.pumpAndSettle();
      expect(set.single, ['assets/people/b.png']);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await show(const {}, locked: true);
      await tester.tap(find.byKey(const Key('entity-more')));
      await tester.pumpAndSettle();
      expect(find.text('Add picture'), findsNothing);
    },
  );
}
