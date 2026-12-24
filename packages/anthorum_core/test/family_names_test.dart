import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

NoteRef _person(String id, String title, [Map<String, Object?> properties = const {}]) => NoteRef(
  id: id,
  path: 'people/$id.typ',
  title: title,
  kind: 'person',
  outgoingLinks: const [],
  properties: properties,
);

const _nora = [
  'Nora Reed, married 1990',
  'Nonna, also known as',
  'Nora Moss, married 1980',
  'Nora Lind, born',
];

void main() {
  test('names are in time order: birth first, aka last', () {
    expect(familyNames(_nora), [
      (name: 'Nora Lind', kind: FamilyNameKind.birth, from: null),
      (name: 'Nora Moss', kind: FamilyNameKind.married, from: '1980'),
      (name: 'Nora Reed', kind: FamilyNameKind.married, from: '1990'),
      (name: 'Nonna', kind: FamilyNameKind.aka, from: null),
    ]);
  });

  test('undated names keep their place; maps and plain items', () {
    final names = familyNames([
      'Nora Hill, changed 2001',
      'Nora Vale, married',
      {'name': 'Tom Reed', 'kind': 'adopted', 'from': 1993},
      'Lind, Nora',
    ]);
    expect(names.map((n) => n.name), ['Tom Reed', 'Nora Vale', 'Nora Hill', 'Lind, Nora']);
    expect(names.first, (name: 'Tom Reed', kind: FamilyNameKind.adopted, from: '1993'));
    expect(familyNames(null), isEmpty);
    expect(familyNames('Nonna').single.kind, FamilyNameKind.aka);
  });

  test('sex', () {
    for (final v in ['male', 'M', ' man ']) {
      expect(familySex(v), FamilySex.male);
    }
    for (final v in ['Female', 'f', 'woman']) {
      expect(familySex(v), FamilySex.female);
    }
    expect(familySex('x'), FamilySex.unknown);
    expect(familySex(null), FamilySex.unknown);
  });

  test('birth line', () {
    expect(familyBirthLine('Nora Reed', familyNames(_nora)), 'born Lind, then Moss');
    expect(familyBirthLine('Tom Reed', familyNames(['Tomas Vale, born', 'Tom Reed, adopted 1993'])), 'born Tomas Vale');
    expect(familyBirthLine('Nora Lind', familyNames(['Nora Lind, born'])), '');
    expect(familyBirthLine('Nora Reed', familyNames(['Nonna, also known as'])), '');
    expect(familyBirthLine('Nora Reed', const []), '');
  });

  final data = familyOf('nora', [
    _person('nora', 'Nora Reed', {'names': _nora, 'sex': 'f', 'born': '1931', 'died': '2009'}),
    _person('ada', 'Ada Reed'),
    _person('tom', 'Tom Reed', {
      'parents': '[[nora]]',
      'adoptive_parents': ['[[ada|Ada 1900]] adopted 1993'],
      'sex': 'other',
    }),
  ]);

  test('the tree carries names, sex, death and adoption', () {
    expect(data.names.keys, ['nora']);
    expect(data.sexes, {'nora': FamilySex.female, 'tom': FamilySex.unknown});
    expect(data.died, {'nora': '2009'});
    expect(data.adopted, {'tom': '1993'});
    expect(data.extras.adoptiveParents, {
      'tom': ['ada'],
    });
  });

  test('a plain adoptive link has no date', () {
    final plain = familyOf('kid', [
      _person('kid', 'Kid Vale', {'adoptive_parents': '[[mum]]'}),
      _person('mum', 'Mum Vale'),
    ]);
    expect(plain.extras.adoptiveParents, {
      'kid': ['mum'],
    });
    expect(plain.adopted, isEmpty);
  });

  test('a subset keeps them', () {
    final cut = familySubset(data, {'nora', 'tom'});
    expect(cut.names.keys, ['nora']);
    expect(cut.sexes.keys, unorderedEquals(['nora', 'tom']));
    expect(cut.died, {'nora': '2009'});
    expect(cut.adopted, isEmpty);
    expect(familySubset(data, {'ada', 'tom'}).adopted, {'tom': '1993'});
  });

  test('the surname filter matches other names', () {
    final faded = familyFaded(data, 'nora', FamilyFilter(surname: familySurnameKey('Moss')));
    expect(faded, {'ada', 'tom'});
  });

  test('an earlier pack is old only when untouched', () {
    expect(isFamilyPackOld(jsonEncode(kFamilyOntologyV2)), isTrue);
    expect(isFamilyPackOld(jsonEncode(kFamilyOntologyV1)), isTrue);
    expect(isFamilyPackOld(familyPackJson()), isFalse);
    expect(isFamilyPackOld(jsonEncode({...kFamilyOntologyV2, 'mine': true})), isFalse);
  });

  test('a shared tree drops names and sex of a living person', () async {
    final root = await Directory.systemTemp.createTemp('family_names');
    addTearDown(() => root.delete(recursive: true));
    final file = File('${root.path}/notes/records/person/family-kid.typ');
    await file.parent.create(recursive: true);
    await file.writeAsString(
      '#import "/_system/pkm.typ" as tylog\n\n'
      '#show: tylog.note.with(\n'
      '  id: "family-kid",\n'
      '  title: "Kid Example",\n'
      '  kind: "person",\n'
      '  tags: ("family-tree", ),\n'
      '  properties: ("born": "1990", "names": ("Kid Sample, born", ), "sex": "female", ),\n'
      ')\n',
    );
    final storage = LocalVaultStorage(root);
    final package = await buildSharePackage(
      storage,
      await scanVaultStorage(storage),
      const ShareRecord(
        id: 'family-tree',
        name: 'Family tree',
        select: ShareSelect(tags: ['family-tree']),
        living: 'limited',
      ),
      ownerId: '0123456789abcdef0123456789abcdef',
      ownerName: 'Owner',
      builtAt: DateTime.utc(2026, 12, 24),
    );
    final text = utf8.decode(
      ZipDecoder().decodeBytes(package.zip).findFile('notes/records/person/family-kid.typ')!.content,
    );
    expect(text, contains('"born": "1990"'));
    expect(text, isNot(contains('Kid Sample')));
    expect(text, isNot(contains('"sex"')));
    expect(package.droppedFields, {'names': 1, 'sex': 1});
  });
}
