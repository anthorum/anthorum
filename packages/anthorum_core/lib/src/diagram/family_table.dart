import '../models.dart';
import '../table/column_types.dart';
import '../table/table_data.dart';
import 'family_layout.dart';
import 'family_notes.dart';
import 'family_view.dart';

/// The columns of [familyTable], as filters and saved views name them.
abstract final class FamilyField {
  static const name = 'name';
  static const surname = 'surname';
  static const born = 'born';
  static const died = 'died';
  static const decade = 'decade';
  static const generation = 'generation';
  static const side = 'side';
  static const parents = 'parents';
  static const partners = 'partners';
  static const unsure = 'unsure';
}

/// The generation [up] rows above the tree's own person (below when negative).
String familyGenerationName(int up) => switch (up) {
  0 => 'Own generation',
  1 => 'Parents',
  2 => 'Grandparents',
  -1 => 'Children',
  -2 => 'Grandchildren',
  > 0 => '$up generations up',
  _ => '${-up} generations down',
};

/// The people of a family tree as a read-only table, one row per person in the
/// order of [FamilyTreeData.people], so the filters, sorting and grouping of
/// tables work on them. Sides and generations are told from [home].
TableData familyTable(
  FamilyTreeData data,
  String home,
  Iterable<NoteRef> notes, {
  String title = 'Family tree',
}) {
  final byId = {for (final note in notes) note.id: note};
  final rows = familyGenerations(data.people, extras: data.extras);
  final own = rows[home] ?? 0;
  final sides = familySides(data, home);
  final surnames = {
    for (final s in familySurnames(data)) s.key: s.label,
  };
  final years = familyBornYears(data);
  String nameOf(String id) => data.titles[id] ?? id;
  String surnameOf(String id) {
    final word = nameOf(id).trim().split(RegExp(r'\s+')).first;
    return surnames[familySurnameKey(word)] ?? word.replaceAll(RegExp(r'[()\[\],.]'), '');
  }

  String decadeOf(String id) => switch (years[id]) {
    final year? => '${year ~/ 10 * 10}s',
    null => '',
  };
  final partners = {for (final p in data.people) p.id: <String>{?p.spouse}};
  for (final p in data.people) {
    if (p.spouse case final spouse?) partners[spouse]?.add(p.id);
  }
  for (final p in data.extras.partnerships) {
    partners[p.a]?.add(p.b);
    partners[p.b]?.add(p.a);
  }
  final unsure = data.unsure.isNotEmpty;
  final ups = {for (final row in rows.values) own - row}.toList()..sort((a, b) => b.compareTo(a));
  return TableData(
    title: title,
    readOnly: true,
    canDeleteRows: false,
    fixedColumns: true,
    rowPaths: [for (final p in data.people) byId[p.id]?.path ?? ''],
    // What the app works out is `readOnly`; the rest is written on the
    // person's page, and a table offers "No born" and the like for it.
    columns: [
      const TableColumn(FamilyField.name, ColumnType.text, label: 'Name'),
      const TableColumn(FamilyField.born, ColumnType.number, label: 'Birth year'),
      const TableColumn(FamilyField.died, ColumnType.number, label: 'Death year'),
      TableColumn(
        FamilyField.generation,
        ColumnType.select,
        label: 'Generation',
        options: [for (final up in ups) familyGenerationName(up)],
        ordered: true,
        readOnly: true,
      ),
      TableColumn(
        FamilyField.side,
        ColumnType.multiSelect,
        label: 'Side',
        options: [for (final parent in sides.keys) nameOf(parent)],
        multiple: true,
        readOnly: true,
      ),
      TableColumn(
        FamilyField.surname,
        ColumnType.select,
        label: 'Surname',
        options: {for (final p in data.people) surnameOf(p.id)}.toList()..sort(),
        readOnly: true,
      ),
      TableColumn(
        FamilyField.decade,
        ColumnType.select,
        label: 'Decade',
        options: {for (final p in data.people) ?_filled(decadeOf(p.id))}.toList()..sort(),
        ordered: true,
        readOnly: true,
      ),
      const TableColumn(FamilyField.parents, ColumnType.text, label: 'Parents'),
      const TableColumn(FamilyField.partners, ColumnType.text, label: 'Partners'),
      if (unsure) const TableColumn(FamilyField.unsure, ColumnType.checkbox, label: 'Unsure', readOnly: true),
    ],
    rows: [
      for (final p in data.people)
        [
          nameOf(p.id),
          '${years[p.id] ?? ''}',
          '${familyYear('${byId[p.id]?.properties['died'] ?? ''}') ?? ''}',
          familyGenerationName(own - (rows[p.id] ?? own)),
          joinMultiSelect([
            for (final side in sides.entries)
              if (side.value.contains(p.id)) nameOf(side.key),
          ]),
          surnameOf(p.id),
          decadeOf(p.id),
          {...p.parents, ...?data.extras.adoptiveParents[p.id]}.map(nameOf).join(', '),
          (partners[p.id]!.map(nameOf).toList()..sort()).join(', '),
          if (unsure) '${data.unsure.contains(p.id)}',
        ],
    ],
  );
}

String? _filled(String value) => value.isEmpty ? null : value;
