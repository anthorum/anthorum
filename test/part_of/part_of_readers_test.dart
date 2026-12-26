import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/table/relation_picker.dart';
import 'package:anthorum_ui/ds/property_pill.dart';
import 'package:anthorum/widgets/entity_relationships.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/memory_vault.dart';

String _note(String id, String title, String kind, {String extra = ''}) =>
    '#show: tylog.note.with(id: "$id", title: "$title", kind: "$kind"$extra)\n';

Future<VaultIndex> _fixture() async {
  final storage = MemoryVault();
  await storage.writeText('notes/parent.typ', _note('par-1', 'Parent One', 'place', extra: ', aliases: ("Mother",)'));
  const forms = ['par-1', '[[par-1|Parent One]]', 'Mother', '[[Parent One]]'];
  for (var i = 0; i < forms.length; i++) {
    await storage.writeText('notes/child-$i.typ', _note(
      'child-$i', 'Child $i', 'place',
      extra: ', properties: ("part_of": ("${forms[i]}",),)',
    ));
    await storage.writeText('notes/item-$i.typ', _note(
      'item-$i', 'Item $i', 'equipment',
      extra: ', properties: ("location": "[[child-$i|Child $i]]",)',
    ));
  }
  await storage.writeText('notes/missing.typ', _note('missing', 'Missing', 'place', extra: ', properties: ("part_of": ("[[gone-9|Gone]]",),)'));
  await storage.writeText('notes/external.typ', _note('external', 'External', 'place', extra: ', properties: ("part_of": ("[[olt-5|Lab]]",),)'));
  await storage.writeText('$ontologyDir/test.json', jsonEncode({
    'schema': 1,
    'id': 'test',
    'slots': {'part_of': {'type': 'entity', 'range': 'place'}},
  }));
  return scanVaultStorage(storage);
}

void main() {
  late VaultIndex index;
  setUp(() async => index = await _fixture());

  test('all forms participate in parent and location queries', () {
    expect(
      childrenByParent(index.notes)['par-1']!.map((n) => n.id),
      unorderedEquals(['child-0', 'child-1', 'child-2', 'child-3']),
    );
    expect(
      pointingInto(index, 'location', 'par-1').map((n) => n.id),
      unorderedEquals(['item-0', 'item-1', 'item-2', 'item-3']),
    );
  });

  testWidgets('each Part of row shows the live parent title', (tester) async {
    for (var i = 0; i < 4; i++) {
      final child = index.notes.singleWhere((n) => n.id == 'child-$i');
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: EntityRelationships(
        note: child, index: index, onAdd: () {}, onRemove: (_) {}, onOpen: (_) {},
      ))));
      await tester.pumpAndSettle();
      expect(find.text('Part of'), findsOneWidget);
      expect(find.byType(PropertyPill), findsOneWidget);
      expect(find.descendant(of: find.byType(PropertyPill), matching: find.text('Parent One')), findsOneWidget);
    }
  });

  testWidgets('each picker subtitle names the parent', (tester) async {
    for (var i = 0; i < 4; i++) {
      final child = index.notes.singleWhere((n) => n.id == 'child-$i');
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
        builder: (context) => TextButton(
          onPressed: () => pickRelation(context,
            column: const TableColumn('location', ColumnType.entity),
            candidates: [child], allNotes: index.notes,
            create: (_) async => null,
          ),
          child: const Text('Open picker'),
        ),
      ))));
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      final tile = find.ancestor(of: find.text('Child $i'), matching: find.byType(ListTile));
      expect(find.descendant(of: tile, matching: find.textContaining('part of Parent One')), findsOneWidget);
      await tester.tap(find.text('Child $i'));
      await tester.pumpAndSettle();
    }
  });

  test('ontology sees the link target and link health distinguishes missing and external targets', () {
    final child = index.notes.singleWhere((n) => n.id == 'child-1');
    expect(child.partOf, ['par-1']);
    expect(index.problems.where((p) => p.code == 'ontology' && p.subject == child.path), isEmpty);
    final ontology = Ontology(const [kCoreOntology, {
      'slots': {'part_of': {'type': 'entity', 'range': 'place'}},
    }]);
    final seen = <String>[];
    expect(ontology.check(child.kind, {'part_of': child.partOf}, (target) {
      seen.add(target);
      return 'place';
    }), isEmpty);
    expect(seen, ['par-1']);
    final broken = index.problems.where((p) => p.code == 'broken-link').toList();
    expect(broken.where((p) => p.subject == child.path), isEmpty);
    expect(broken.where((p) => p.subject == 'notes/missing.typ' && p.message.contains('gone-9')), hasLength(1));
    expect(broken.where((p) => p.subject == 'notes/external.typ'), isEmpty);
  });
}
