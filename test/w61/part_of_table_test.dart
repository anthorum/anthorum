import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/table/entity_table_source.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../w48/typst_compile.dart';

String _note(
  String id,
  String title,
  String kind, {
  Map<String, Object?> properties = const {},
  String? project,
}) {
  var text = replaceNoteHeader(
    '',
    NoteMetadataDraft(id: id, title: title, kind: kind, properties: properties),
  );
  if (project != null)
    text = replaceNoteFields(text, {'project': '"$project"'});
  return '$text\nA body that must stay unchanged.\n';
}

String _withoutPartOf(String text) => removeNoteProperty(text, 'part_of');

String? _partOfPropertyText(String text) =>
    RegExp(r'"part_of": \([^)]*\)').firstMatch(text)?.group(0);

int _partOfColumn(TableData data) =>
    data.columns.indexWhere((column) => column.name == 'part_of');

void main() {
  late Map<String, String> files;
  late EntityTableSource source;

  setUp(() {
    files = {
      'notes/proj.typ': _note('proj-1', 'Thesis project', 'project'),
      'notes/lab.typ': _note('lab-1', 'Lab', 'project'),
      'notes/ana.typ': _note('ana', 'Ana', 'person'),
      'notes/cy.typ': _note('cy', 'Cy', 'person', project: 'lab-1'),
      'notes/di.typ': _note('di', 'Di', 'person'),
    };
    source = EntityTableSource(
      kind: 'person',
      notes: () => [
        for (final entry in files.entries) scanNote(entry.key, entry.value),
      ],
      mutateNote: (path, mutate) async {
        files[path] = mutate(files[path]!);
        return true;
      },
      createEntity: (name, fields) async => null,
    );
  });

  test('reads every part_of form as a live, removable parent link', () async {
    for (final raw in [
      '[[proj-1|Thesis project]]',
      'proj-1',
      'Thesis project',
      '[[Thesis project]]',
    ]) {
      files['notes/ana.typ'] = _note(
        'ana',
        'Ana',
        'person',
        properties: {
          'part_of': [raw],
        },
      );
      final data = await source.load();
      final column = _partOfColumn(data);
      final row = data.rows.indexWhere((values) => values.first == 'Ana');
      expect(data.rows[row][column], '[[proj-1|Thesis project]]', reason: raw);
      final edited = List<String>.of(data.rows[row])..[column] = '';
      expect(
        await source.save(TableChanges(edited: {row: edited})),
        SaveResult.saved,
      );
      expect(
        scanNote(
          'notes/ana.typ',
          files['notes/ana.typ']!,
        ).properties.containsKey('part_of'),
        isFalse,
        reason: raw,
      );
    }
  });

  test('removes explicit parent while keeping project parent fixed', () async {
    files['notes/cy.typ'] = _note(
      'cy',
      'Cy',
      'person',
      properties: {
        'part_of': ['[[proj-1|Thesis project]]'],
      },
      project: 'lab-1',
    );
    final data = await source.load();
    final column = _partOfColumn(data);
    final row = data.rows.indexWhere((values) => values.first == 'Cy');
    expect(data.rows[row][column], '[[proj-1|Thesis project]], [[lab-1|Lab]]');
    final edited = List<String>.of(data.rows[row])..[column] = '[[lab-1|Lab]]';
    expect(
      await source.save(TableChanges(edited: {row: edited})),
      SaveResult.saved,
    );
    expect(
      scanNote(
        'notes/cy.typ',
        files['notes/cy.typ']!,
      ).properties.containsKey('part_of'),
      isFalse,
    );
  });

  testWidgets('switch-off writes bare ids and changes only part_of', (
    tester,
  ) async {
    partOfWritesLinks = false;
    addTearDown(() => partOfWritesLinks = true);
    files['notes/ana.typ'] = _note(
      'ana',
      'Ana',
      'person',
      properties: {'email': 'ana@x.pt'},
    );
    final before = files['notes/ana.typ']!;
    final data = await source.load();
    final column = _partOfColumn(data);
    final row = data.rows.indexWhere((values) => values.first == 'Ana');
    final edited = List<String>.of(data.rows[row])
      ..[column] = '[[proj-1|Thesis project]], [[lab-1|Lab]]';
    expect(
      await source.save(TableChanges(edited: {row: edited})),
      SaveResult.saved,
    );
    final after = files['notes/ana.typ']!;
    expect(after, contains('"part_of": ("proj-1", "lab-1",)'));
    expect(_withoutPartOf(after), _withoutPartOf(before));
    await expectTypstCompiles(tester, after);
  });

  testWidgets(
    'link mode writes links, preserves other bytes, and scans to ids',
    (tester) async {
      partOfWritesLinks = true;
      addTearDown(() => partOfWritesLinks = true);
      files['notes/ana.typ'] = _note(
        'ana',
        'Ana',
        'person',
        properties: {'email': 'ana@x.pt'},
      );
      final before = files['notes/ana.typ']!;
      final data = await source.load();
      final column = _partOfColumn(data);
      final row = data.rows.indexWhere((values) => values.first == 'Ana');
      final edited = List<String>.of(data.rows[row])
        ..[column] = '[[proj-1|Thesis project]], [[lab-1|Lab]]';
      expect(
        await source.save(TableChanges(edited: {row: edited})),
        SaveResult.saved,
      );
      final after = files['notes/ana.typ']!;
      expect(
        after,
        contains('"part_of": ("[[proj-1|Thesis project]]", "[[lab-1|Lab]]",)'),
      );
      expect(_withoutPartOf(after), _withoutPartOf(before));
      await expectTypstCompiles(tester, after);
      expect(scanNote('notes/ana.typ', after).partOf, ['proj-1', 'lab-1']);
    },
  );

  test('link mode leaves an untouched bare-id value byte for byte', () async {
    partOfWritesLinks = true;
    addTearDown(() => partOfWritesLinks = true);
    files['notes/ana.typ'] = _note(
      'ana',
      'Ana',
      'person',
      properties: {
        'part_of': ['proj-1'],
        'email': 'old',
      },
    );
    final before = files['notes/ana.typ']!;
    final data = await source.load();
    final row = data.rows.indexWhere((values) => values.first == 'Ana');
    final email = data.columns.indexWhere((column) => column.name == 'email');
    final edited = List<String>.of(data.rows[row])..[email] = 'new';
    expect(
      await source.save(TableChanges(edited: {row: edited})),
      SaveResult.saved,
    );
    expect(
      _partOfPropertyText(files['notes/ana.typ']!),
      _partOfPropertyText(before),
    );
  });

  testWidgets(
    'link mode removes the last parent without writing an empty list',
    (tester) async {
      partOfWritesLinks = true;
      addTearDown(() => partOfWritesLinks = true);
      files['notes/ana.typ'] = _note(
        'ana',
        'Ana',
        'person',
        properties: {
          'part_of': ['proj-1'],
        },
      );
      final data = await source.load();
      final column = _partOfColumn(data);
      final row = data.rows.indexWhere((values) => values.first == 'Ana');
      final edited = List<String>.of(data.rows[row])..[column] = '';
      expect(
        await source.save(TableChanges(edited: {row: edited})),
        SaveResult.saved,
      );
      final after = files['notes/ana.typ']!;
      expect(after, isNot(contains('"part_of"')));
      await expectTypstCompiles(tester, after);
    },
  );

  test('title collisions resolve to the first note match', () async {
    files['notes/proj-2.typ'] = _note('proj-2', 'Thesis project', 'project');
    files['notes/ana.typ'] = _note(
      'ana',
      'Ana',
      'person',
      properties: {
        'part_of': ['Thesis project'],
      },
    );
    final data = await source.load();
    final row = data.rows.indexWhere((values) => values.first == 'Ana');
    expect(data.rows[row][_partOfColumn(data)], '[[proj-1|Thesis project]]');
  });

  test('link mode detects an external part_of edit after load', () async {
    partOfWritesLinks = true;
    addTearDown(() => partOfWritesLinks = true);
    files['notes/ana.typ'] = _note(
      'ana',
      'Ana',
      'person',
      properties: {
        'part_of': ['proj-1'],
      },
    );
    final data = await source.load();
    final column = _partOfColumn(data);
    final row = data.rows.indexWhere((values) => values.first == 'Ana');
    files['notes/ana.typ'] = replaceNoteProperty(
      files['notes/ana.typ']!,
      'part_of',
      ['lab-1'],
    );
    final edited = List<String>.of(data.rows[row])..[column] = '[[lab-1|Lab]]';
    expect(
      await source.save(TableChanges(edited: {row: edited})),
      SaveResult.changedOnDisk,
    );
  });
}
