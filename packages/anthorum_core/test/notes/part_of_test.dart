import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

class _Inspector implements TypstInspector {
  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async => [
    const TypstMetadataRecord(
      label: '<tylog-note>',
      value: {
        'schema': 1,
        'entity': 'note',
        'id': 'person',
        'title': 'Person',
        'kind': 'person',
        'project': 'legacy',
        'properties': {
          'part_of': ['lab', 'lab'],
        },
      },
    ),
  ];
}

void main() {
  test('project is an entity kind and remains standard', () {
    expect(entityNoteKinds, contains('project'));
    expect(structuralNoteKinds, isNot(contains('project')));
    expect(standardNoteKinds, contains('project'));
  });

  for (final (value, project, expected) in [
    ('("lab", "university", "lab",)', '"lab"', ['lab', 'university']),
    ('"lab"', '"legacy"', ['lab', 'legacy']),
    ('()', '"legacy"', ['legacy']),
    ('()', '""', <String>[]),
    ('()', 'none', <String>[]),
  ]) {
    test('fallback part_of $value with project $project', () {
      final note = scanNote(
        'notes/person.typ',
        '#show: tylog.note.with(id: "person", title: "Person", '
            'kind: "person", project: $project, properties: (part_of: $value,))',
      );
      expect(note.partOf, expected);
    });
  }

  test('query and old cached query derive the same parents', () async {
    final root = await Directory.systemTemp.createTemp('tylog-part-of');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText('notes/person.typ', 'Person');
    final index = await scanVaultStorage(storage, inspector: _Inspector());
    final note = index.notes.single;
    expect(note.partOf, ['lab', 'legacy']);
    final old = note.copyWith(partOf: []);
    expect(rederiveNote(old, 'Person', 'new', 0)!.partOf, note.partOf);
  });

  test('partOf defaults, JSON round trip and copyWith', () {
    const note = NoteRef(
      id: 'p',
      path: 'notes/p.typ',
      title: 'P',
      outgoingLinks: [],
      partOf: ['lab', 'university'],
    );
    expect(NoteRef.fromJson(note.toJson()).partOf, note.partOf);
    expect(note.copyWith(title: 'Other').partOf, note.partOf);
    expect(note.copyWith(partOf: []).partOf, isEmpty);
    final old = note.toJson()..remove('partOf');
    expect(NoteRef.fromJson(old).partOf, isEmpty);
  });

  test(
    'children resolve ids first, then titles and aliases without duplicates',
    () {
      const lab = NoteRef(
        id: 'lab',
        path: 'notes/lab.typ',
        title: 'Lab',
        aliases: ['Laboratory'],
        outgoingLinks: [],
      );
      const university = NoteRef(
        id: 'uni',
        path: 'notes/uni.typ',
        title: 'University',
        outgoingLinks: [],
      );
      const collision = NoteRef(
        id: 'other',
        path: 'notes/other.typ',
        title: 'lab',
        outgoingLinks: [],
      );
      const person = NoteRef(
        id: 'person',
        path: 'notes/person.typ',
        title: 'Person',
        kind: 'person',
        outgoingLinks: [],
        partOf: ['lab', 'LABORATORY', 'uNivErSiTy', 'missing'],
      );
      expect(childrenByParent([lab, university, collision, person]), {
        'lab': [person],
        'uni': [person],
      });
    },
  );

  group('partOfTargets', () {
    test('accepts a bare string or a list', () {
      expect(partOfTargets('abc-1'), ['abc-1']);
      expect(partOfTargets(['a', 'b']), ['a', 'b']);
    });

    test('extracts targets from wiki links', () {
      expect(partOfTargets('[[abc-1|Parent One]]'), ['abc-1']);
      expect(partOfTargets(['[[a|A]]', '[[b]]', 'c']), ['a', 'b', 'c']);
    });

    test('drops empty and unsupported values', () {
      expect(partOfTargets(null), []);
      expect(partOfTargets(''), []);
      expect(partOfTargets(['  ', '[[|x]]']), []);
      expect(partOfTargets(5), []);
    });

    test('keeps order and drops exact duplicates', () {
      expect(partOfTargets(['a', '[[a|A]]', 'a']), ['a']);
    });

    test('keeps a comma inside a link title', () {
      expect(partOfTargets('[[id-9|Smith, John]]'), ['id-9']);
    });

    test('trims link target spaces', () {
      expect(partOfTargets(' [[ a | A ]] '), ['a']);
    });
  });

  ({String id, String title})? resolvePartOf(String target) =>
      target == 'a' || target == 'Alpha' ? (id: 'a', title: 'Alpha') : null;

  group('partOfValue with links disabled', () {
    test('keeps targets as supplied', () {
      partOfWritesLinks = false;
      addTearDown(() => partOfWritesLinks = true);
      expect(partOfValue(['a', 'Zed'], resolvePartOf), ['a', 'Zed']);
    });
  });

  group('partOfValue with links enabled', () {
    setUp(() {
      partOfWritesLinks = true;
    });

    test('writes resolved and unresolved links', () {
      expect(
        partOfValue(['a', 'Zed'], resolvePartOf),
        ['[[a|Alpha]]', '[[Zed]]'],
      );
    });

    test('deduplicates a parent supplied by id and title', () {
      expect(partOfValue(['Alpha', 'a'], resolvePartOf), ['[[a|Alpha]]']);
    });

    test('cleans brackets from a resolved title', () {
      expect(
        partOfValue(
          ['a'],
          (target) => target == 'a' ? (id: 'a', title: 'Plan [v2]') : null,
        ),
        ['[[a|Plan (v2)]]'],
      );
    });

    test('returns an empty list for empty input', () {
      expect(partOfValue([], resolvePartOf), []);
    });

    test('refreshes labels on round trip', () {
      expect(
        partOfValue(partOfTargets(['[[a|Old label]]']), resolvePartOf),
        ['[[a|Alpha]]'],
      );
    });
  });
}
