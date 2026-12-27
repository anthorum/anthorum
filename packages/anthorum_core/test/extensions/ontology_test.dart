import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

const _techlab = {
  'schema': 1,
  'id': 'techlab',
  'classes': {
    'lab': {
      'is_a': 'place',
      'fields': ['capacity'],
    },
  },
  'slots': {
    'capacity': {'type': 'number'},
    'bought': {'type': 'date'},
    'location': {
      'type': 'entity',
      'range': 'place',
      'domain': ['equipment'],
      'max': 1,
    },
    'status': {
      'values': ['ok', 'broken'],
      'domain': ['equipment'],
    },
  },
};

String _note(String id, String kind, [String body = '']) =>
    '''
#show: tylog.note.with(
  id: "$id",
  title: "$id",
  kind: "$kind",
)

$body
''';

void main() {
  final ontology = Ontology(const [kCoreOntology, _techlab]);
  String? kindOf(String ref) => const {'Lab 1': 'lab', 'Ana': 'person'}[ref];

  test('core ontology includes paper fields', () {
    expect(kCoreOntology['classes'], contains('paper'));
    expect(Ontology.core.classes['paper']?['label'], 'Paper');
    expect(Ontology.core.fieldsFor('paper'), [
      'citekey',
      'doi',
      'year',
      'authors',
    ]);
  });

  test('a subclass inherits fields and is its ancestors', () {
    expect(ontology.fieldsFor('lab'), ['address', 'link', 'capacity']);
    expect(ontology.isA('lab', 'place'), isTrue);
    expect(ontology.isA('place', 'lab'), isFalse);
    expect(Ontology.core.fieldsFor('club'), isEmpty);
  });

  test('a later document refines a class without dropping the rest', () {
    final merged = Ontology([
      kCoreOntology,
      {
        'classes': {
          'Person': {'icon': 'star'},
          'a': {'is_a': 'b'},
          'b': {'is_a': 'a'},
        },
      },
    ]);
    expect(merged.fieldsFor('person'), ['email', 'link']);
    expect(merged.classes['person']!['icon'], 'star');
    expect(merged.lineage('a'), ['a', 'b']);
  });

  test('facets: type, range, enum, cardinality, domain', () {
    expect(
      ontology.check('equipment', {
        'location': '[[Lab 1]]',
        'status': 'ok',
        'bought': '2026-11-23',
        'capacity': 4,
      }, kindOf),
      isEmpty,
    );
    expect(
      ontology.check('equipment', {
        'location': '[[Ana]], [[Lab 1]]',
        'status': 'lost',
        'bought': 'last year',
        'capacity': 'many',
        'location2': 'ignored',
      }, kindOf),
      [
        '"location" has 2 values, at most 1',
        '"location": "Ana" is a person, expected place',
        '"status": "lost" is not one of ok, broken',
        '"bought": "last year" is not a date (YYYY-MM-DD)',
        '"capacity": "many" is not a number',
      ],
    );
    // A year or a month alone is all that is known of many dates.
    for (final (value, ok) in [
      ('1863', true),
      ('1863-05', true),
      ('1863-13', false),
      ('63', false),
      ('18635', false),
    ]) {
      expect(
        ontology.check('equipment', {'bought': value}, kindOf),
        ok ? isEmpty : hasLength(1),
        reason: value,
      );
    }
    // Outside the slot's domain, and unresolved references, are not judged.
    expect(ontology.check('article', {'status': 'unread'}, kindOf), isEmpty);
    expect(
      ontology.check('equipment', {'location': 'Nowhere'}, kindOf),
      isEmpty,
    );
  });

  test('slotFor resolves class overrides and inherited domains', () {
    expect(ontology.slotFor('equipment', 'status')?['values'], [
      'ok',
      'broken',
    ]);
    expect(ontology.slotFor('person', 'status'), isNull);
    expect(ontology.slotFor('lab', 'capacity')?['type'], 'number');
    expect(ontology.slotFor('lab', 'nothing'), isNull);
    final inherited = Ontology([
      kCoreOntology,
      _techlab,
      {
        'classes': {
          'laptop': {'is_a': 'equipment'},
        },
      },
    ]);
    expect(inherited.slotFor('laptop', 'location'), isNotNull);

    final overrides = Ontology([
      kCoreOntology,
      {
        'slots': {
          'status': {
            'values': ['x'],
          },
          'gizmo.status': {
            'options': ['a', 'b'],
            'max': 1,
          },
        },
        'classes': {
          'gizmo': {},
          'gizmo2': {'is_a': 'gizmo'},
          'other': {},
        },
      },
    ]);
    expect(overrides.slotFor('gizmo', 'status')?['options'], ['a', 'b']);
    expect(overrides.slotFor('gizmo2', 'status')?['options'], ['a', 'b']);
    expect(overrides.slotFor('other', 'status')?['values'], ['x']);
  });

  test('boolean, URL, email, and suggestion facets', () {
    final typed = Ontology([
      kCoreOntology,
      {
        'slots': {
          'flag': {'type': 'boolean'},
          'site': {'type': 'url'},
          'mail': {'type': 'email'},
          'odd': {'type': 'weird'},
        },
      },
    ]);
    expect(
      typed.check('x', {
        'flag': 'true',
        'site': 'https://a.org/x',
        'mail': 'a@b.co',
      }, kindOf),
      isEmpty,
    );
    expect(typed.check('x', {'flag': false}, kindOf), isEmpty);
    expect(typed.check('x', {'flag': 'yes'}, kindOf), [
      '"flag": "yes" is not a boolean (true or false)',
    ]);
    expect(typed.check('x', {'site': 'ftp://a'}, kindOf), [
      '"site": "ftp://a" is not a URL (http or https)',
    ]);
    expect(typed.check('x', {'site': 'not a url'}, kindOf), [
      '"site": "not a url" is not a URL (http or https)',
    ]);
    expect(typed.check('x', {'mail': 'a@b'}, kindOf), [
      '"mail": "a@b" is not an email address',
    ]);
    expect(typed.check('x', {'odd': 'anything'}, kindOf), isEmpty);

    final suggestions = Ontology([
      kCoreOntology,
      {
        'slots': {
          'gizmo.status': {
            'options': ['a'],
            'max': 1,
          },
        },
      },
    ]);
    expect(suggestions.check('gizmo', {'status': 'zzz'}, kindOf), isEmpty);
    expect(
      suggestions.check('gizmo', {
        'status': ['a', 'b'],
      }, kindOf),
      ['"status" has 2 values, at most 1'],
    );
  });

  test('slot labels and managed flags', () {
    final marked = Ontology([
      kCoreOntology,
      {
        'slots': {
          'url': {'type': 'url', 'label': 'Source link', 'managed': true},
          'status': {},
          'gizmo.id': {'managed': true},
        },
        'classes': {'x': {}, 'gizmo': {}, 'other': {}},
      },
    ]);
    expect(marked.slotFor('x', 'url')?['label'], 'Source link');
    expect(marked.isManaged('x', 'url'), isTrue);
    expect(marked.isManaged('x', 'status'), isFalse);
    expect(marked.isManaged('x', 'missing'), isFalse);
    expect(marked.isManaged('gizmo', 'id'), isTrue);
    expect(marked.isManaged('other', 'id'), isFalse);
  });

  test('exportDomain writes slot types and labels to Turtle', () async {
    final root = await Directory.systemTemp.createTemp('tylog-export-');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      '$ontologyDir/demo.json',
      jsonEncode({
        'schema': 1,
        'id': 'demo',
        'slots': {
          'flag': {'type': 'boolean'},
          'site': {'type': 'url', 'label': 'Home page'},
          'n': {'type': 'number'},
        },
      }),
    );
    final index = await scanVaultStorage(storage);
    final files = await exportDomain(storage, index, 'demo');
    final ttl = files['demo.ttl']!;
    expect(ttl, contains('<urn:tylog:slot#flag> rdfs:range xsd:boolean .'));
    expect(ttl, contains('<urn:tylog:slot#site> rdfs:range xsd:anyURI .'));
    expect(ttl, contains('<urn:tylog:slot#site> rdfs:label "Home page" .'));
    expect(ttl, contains('<urn:tylog:slot#n> rdfs:range xsd:decimal .'));
  });

  test('the shipped TechLAB domain extends the core', () {
    final techlab = Ontology([
      kCoreOntology,
      jsonDecode(File('../../docs/ontology/techlab.json').readAsStringSync()),
    ]);
    expect(techlab.fieldsFor('lab'), ['address', 'link', 'capacity']);
    expect(techlab.isA('booking', 'event'), isTrue);
    expect(
      techlab.check('lab', {'capacity': 'big'}, (_) => null),
      hasLength(1),
    );
  });

  test('scan reports violations and a broken ontology file', () async {
    final root = await Directory.systemTemp.createTemp('tylog-ontology-');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText('notes/ana.typ', _note('Ana', 'person'));
    await storage.writeText('notes/lab.typ', _note('Lab 1', 'lab'));
    await storage.writeText(
      'notes/laser.typ',
      _note('Laser', 'equipment', 'location:: [[Ana]]\nstatus:: ok'),
    );
    await storage.writeText(
      'notes/printer.typ',
      _note('Printer', 'equipment', 'location:: [[Lab 1]]'),
    );
    await storage.writeText('$ontologyDir/techlab.json', jsonEncode(_techlab));
    await storage.writeText('$ontologyDir/bad.json', '{"schema": 2}');

    final index = await scanVaultStorage(storage);
    expect(
      [
        for (final p in index.problems)
          if (p.code.startsWith('ontology')) '${p.subject}: ${p.message}',
      ],
      unorderedEquals([
        '$ontologyDir/bad.json: This ontology file could not be read.',
        'notes/laser.typ: "location": "Ana" is a person, expected place',
      ]),
    );
  });

  test('a day that does not exist is not a date', () {
    final ontology = Ontology([_techlab]);
    List<String> check(String day) =>
        ontology.check('equipment', {'bought': day}, (_) => null);
    for (final good in ['2024-02-29', '2026-02-28T10:00', '2026', '2026-02']) {
      expect(check(good), isEmpty, reason: good);
    }
    for (final bad in [
      '2026-02-31',
      '2025-02-29',
      '2026-13-01',
      '2026-04-31',
    ]) {
      expect(check(bad), hasLength(1), reason: bad);
    }
  });

  test('a file that can not be opened is a problem, not a crash', () async {
    final root = await Directory.systemTemp.createTemp('ontology_gone_');
    addTearDown(() => root.delete(recursive: true));
    final storage = _Unreadable(root, '$ontologyDir/gone.json');
    await storage.writeText('$ontologyDir/gone.json', '{"schema":1}');
    await storage.writeText('$ontologyDir/techlab.json', jsonEncode(_techlab));
    final loaded = await loadOntology(storage);
    expect(loaded.problems.single.subject, '$ontologyDir/gone.json');
    expect(loaded.ontology.hasSlot('capacity'), isTrue);
  });

  test('exportDomain follows a slot of one class', () async {
    final root = await Directory.systemTemp.createTemp('ontology_slot_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText(
      '$ontologyDir/demo.json',
      jsonEncode({
        'schema': 1,
        'id': 'demo',
        'classes': {
          'equipment': <String, Object?>{},
          'camera': {'is_a': 'equipment'},
        },
        'slots': {
          'equipment.location': {'type': 'entity'},
        },
      }),
    );
    NoteRef note(String id, String kind, [String? location]) => NoteRef(
      id: id,
      path: 'notes/$id.typ',
      title: id,
      kind: kind,
      outgoingLinks: const [],
      properties: {'location': ?location},
    );
    final notes = [note('room', 'place'), note('cam', 'camera', '[[room]]')];
    final files = await exportDomain(
      storage,
      VaultIndex(
        notesByPath: {for (final n in notes) n.path: n},
        backlinksByTarget: const {},
        attachmentBacklinksByPath: const {},
        problems: const [],
        tasks: const [],
      ),
      'demo',
    );
    expect(
      files['demo.ttl'],
      contains(
        '<urn:tylog:entity#cam> <urn:tylog:slot#equipment.location> '
        '<urn:tylog:entity#room> .',
      ),
    );
  });

  test('a folder that can not be listed is a problem, not a crash', () async {
    final loaded = await loadOntology(_NoListing(Directory.systemTemp));
    expect(loaded.problems.single.code, 'ontology-file');
    expect(loaded.domains, isEmpty);
  });
}

class _Unreadable extends LocalVaultStorage {
  _Unreadable(super.root, this.path);
  final String path;

  @override
  Future<Uint8List> readBytes(String path) => path == this.path
      ? throw const FileSystemException('Permission denied')
      : super.readBytes(path);
}

class _NoListing extends LocalVaultStorage {
  _NoListing(super.root);

  @override
  Future<bool> exists(String path) async => true;

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) => throw const FileSystemException('Permission denied');
}
