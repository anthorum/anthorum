import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  late Directory root;
  late LocalVaultStorage storage;
  const userPath = '$ontologyDir/user.json';

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tylog-ontology-edit-');
    storage = LocalVaultStorage(root);
  });

  tearDown(() => root.delete(recursive: true));

  Future<Map<String, dynamic>> readUser() async =>
      jsonDecode(await storage.readText(userPath)) as Map<String, dynamic>;

  test('fields added at the same moment all stay', () async {
    await Future.wait([
      for (final key in ['phone', 'fax', 'pager'])
        addOntologyField(storage, kind: 'person', key: key),
    ]);
    final fields = (await loadOntology(storage)).ontology.fieldsFor('person');
    expect(fields, containsAll(['phone', 'fax', 'pager']));
  });

  test('writes nothing while a file of kinds can not be read', () async {
    await addOntologyField(storage, kind: 'person', key: 'phone');
    final before = await storage.readText(userPath);
    expect(
      await addOntologyField(_NoListing(root), kind: 'person', key: 'fax'),
      AddFieldStatus.failed,
    );
    expect(await storage.readText(userPath), before);
    await storage.writeText('$ontologyDir/broken.json', '{');
    expect(
      await addOntologyField(storage, kind: 'person', key: 'fax'),
      AddFieldStatus.failed,
    );
    expect(await storage.readText(userPath), before);
  });

  test('adds a default string field to the user ontology', () async {
    expect(
      await addOntologyField(storage, kind: 'person', key: 'phone'),
      AddFieldStatus.added,
    );
    final user = await readUser();
    expect(user['schema'], 1);
    expect(user['id'], 'user');
    expect(user['classes']['person']['fields'], [
      ...Ontology.core.fieldsFor('person'),
      'phone',
    ]);
    expect(user['slots']['phone'], {
      'domain': ['person'],
    });
    final ontology = (await loadOntology(storage)).ontology;
    expect(ontology.fieldsFor('person'), ['email', 'link', 'phone']);
    expect(ontology.slotFor('person', 'phone'), isNotNull);
  });

  test('writes typed fields and labels while preserving field order', () async {
    await addOntologyField(storage, kind: 'person', key: 'phone');
    await addOntologyField(
      storage,
      kind: 'person',
      key: 'age',
      type: 'number',
      label: 'Last contact',
    );
    await addOntologyField(
      storage,
      kind: 'person',
      key: 'newsletter',
      type: 'boolean',
    );
    final user = await readUser();
    expect(user['classes']['person']['fields'], [
      ...Ontology.core.fieldsFor('person'),
      'phone',
      'age',
      'newsletter',
    ]);
    expect(user['slots']['age'], {
      'type': 'number',
      'label': 'Last contact',
      'domain': ['person'],
    });
    expect(user['slots']['newsletter'], {
      'type': 'boolean',
      'domain': ['person'],
    });
  });

  test('writes only labels that differ from the field key', () async {
    await addOntologyField(storage, kind: 'person', key: 'phone');
    await addOntologyField(
      storage,
      kind: 'person',
      key: 'organization',
      label: 'organization',
    );
    await addOntologyField(
      storage,
      kind: 'person',
      key: 'org_unit',
      label: 'Org unit',
    );

    final slots = (await readUser())['slots'] as Map<String, dynamic>;
    expect(slots['phone'], {
      'domain': ['person'],
    });
    expect(slots['organization'], {
      'domain': ['person'],
    });
    expect(slots['org_unit'], {
      'label': 'Org unit',
      'domain': ['person'],
    });
  });

  test(
    'a real label is written; an existing slot gains no key-equal label',
    () async {
      await addOntologyField(
        storage,
        kind: 'person',
        key: 'organization',
        label: 'Organization',
      );
      await addOntologyField(
        storage,
        kind: 'company',
        key: 'organization',
        label: 'organization',
      );

      final slots = (await readUser())['slots'] as Map<String, dynamic>;
      expect(slots['organization'], {
        'label': 'Organization',
        'domain': ['person'],
      });
      expect((slots['company.organization'] as Map?)?['label'], isNull);
    },
  );

  test('writes select and entity facets with cardinality', () async {
    await addOntologyField(
      storage,
      kind: 'person',
      key: 'role',
      options: ['Engineer', 'Designer'],
    );
    expect((await readUser())['slots']['role'], {
      'options': ['Engineer', 'Designer'],
      'max': 1,
      'domain': ['person'],
    });
    await addOntologyField(
      storage,
      kind: 'person',
      key: 'roles',
      options: ['Engineer', 'Designer'],
      multiple: true,
    );
    expect((await readUser())['slots']['roles'], {
      'options': ['Engineer', 'Designer'],
      'domain': ['person'],
    });

    await addOntologyField(
      storage,
      kind: 'person',
      key: 'org',
      type: 'entity',
      range: 'organization',
    );
    expect((await readUser())['slots']['org'], {
      'type': 'entity',
      'range': 'organization',
      'max': 1,
      'domain': ['person'],
    });
    await addOntologyField(
      storage,
      kind: 'person',
      key: 'orgs',
      type: 'entity',
      range: 'organization',
      multiple: true,
    );
    expect((await readUser())['slots']['orgs'], {
      'type': 'entity',
      'range': 'organization',
      'domain': ['person'],
    });
  });

  test(
    'is idempotent and reports conflicts without changing the file',
    () async {
      await addOntologyField(storage, kind: 'person', key: 'phone');
      final original = await storage.readText(userPath);
      expect(
        await addOntologyField(storage, kind: 'person', key: 'phone'),
        AddFieldStatus.exists,
      );
      expect(await storage.readText(userPath), original);
      expect(
        await addOntologyField(
          storage,
          kind: 'person',
          key: 'phone',
          type: 'number',
        ),
        AddFieldStatus.conflict,
      );
      expect(await storage.readText(userPath), original);
      expect(
        await addOntologyField(storage, kind: 'person', key: 'part_of'),
        AddFieldStatus.conflict,
      );
      expect(
        await addOntologyField(
          storage,
          kind: 'person',
          key: 'part_of',
          type: 'entity',
        ),
        AddFieldStatus.exists,
      );
    },
  );

  test('validates field keys', () async {
    for (final key in ['Phone', 'my field', '1x', '', 'a-b']) {
      expect(
        await addOntologyField(storage, kind: 'person', key: key),
        AddFieldStatus.invalidKey,
        reason: key,
      );
    }
    expect(
      await addOntologyField(storage, kind: 'person', key: 'phone_2'),
      AddFieldStatus.added,
    );
  });

  test('rejects secret-looking field keys without writing a file', () async {
    for (final key in [
      'password',
      'api_key',
      'token',
      'login_name',
      'pswrd1',
    ]) {
      expect(
        await addOntologyField(storage, kind: 'person', key: key),
        AddFieldStatus.invalidKey,
        reason: key,
      );
    }
    expect(await storage.exists(userPath), isFalse);
  });

  test(
    'writes a kind-specific override when a slot is scoped to another kind',
    () async {
      await storage.writeText(
        '$ontologyDir/pack.json',
        jsonEncode({
          'schema': 1,
          'id': 'pack',
          'classes': {
            'project': {
              'fields': ['status'],
            },
          },
          'slots': {
            'status': {
              'label': 'Status',
              'options': ['a', 'b'],
              'max': 1,
              'domain': ['project'],
            },
          },
        }),
      );

      expect(
        await addOntologyField(
          storage,
          kind: 'person',
          key: 'status',
          label: 'Mood',
          options: ['x', 'y'],
        ),
        AddFieldStatus.added,
      );
      final user = await readUser();
      expect(user['slots'].containsKey('status'), isFalse);
      expect(user['slots']['person.status'], {
        'label': 'Mood',
        'options': ['x', 'y'],
        'max': 1,
      });
      final ontology = (await loadOntology(storage)).ontology;
      expect(ontology.slotFor('project', 'status'), {
        'label': 'Status',
        'options': ['a', 'b'],
        'max': 1,
        'domain': ['project'],
      });
      expect(ontology.slotFor('person', 'status'), {
        'label': 'Mood',
        'options': ['x', 'y'],
        'max': 1,
      });
      expect(ontology.fieldsFor('person'), contains('status'));
    },
  );

  test(
    'T69 adding a field again keeps the entries of its kind override',
    () async {
      await storage.writeText(
        '$ontologyDir/pack.json',
        jsonEncode({
          'schema': 1,
          'id': 'pack',
          'slots': {
            'status': {
              'options': ['a', 'b'],
              'max': 1,
            },
          },
        }),
      );
      await storage.writeText(
        userPath,
        jsonEncode({
          'schema': 1,
          'id': 'user',
          'slots': {
            'person.status': {
              'label': 'Mood',
              'options': ['x', 'y', 'z'],
              'max': 2,
              'hint': 'kept',
            },
          },
        }),
      );
      expect(
        await addOntologyField(
          storage,
          kind: 'person',
          key: 'status',
          label: 'Feeling',
        ),
        AddFieldStatus.added,
      );
      final user = await readUser();
      expect(user['slots']['person.status'], {
        'label': 'Feeling',
        'options': ['x', 'y', 'z'],
        'max': 2,
        'hint': 'kept',
      });
    },
  );

  test(
    'leaves unscoped pack slots global unless adding a kind label override',
    () async {
      await storage.writeText(
        '$ontologyDir/pack.json',
        jsonEncode({
          'schema': 1,
          'id': 'pack',
          'classes': {
            'project': {
              'fields': ['status'],
            },
          },
          'slots': {
            'status': {
              'options': ['a', 'b'],
              'max': 1,
            },
          },
        }),
      );

      expect(
        await addOntologyField(storage, kind: 'person', key: 'status'),
        AddFieldStatus.added,
      );
      var user = await readUser();
      expect(user['classes']['person']['fields'], contains('status'));
      expect(user['slots'], isEmpty);

      await storage.delete(userPath);
      expect(
        await addOntologyField(
          storage,
          kind: 'person',
          key: 'status',
          label: 'Mood',
        ),
        AddFieldStatus.added,
      );
      user = await readUser();
      expect(user['slots'].containsKey('status'), isFalse);
      expect(user['slots']['person.status'], {
        'label': 'Mood',
        'options': ['a', 'b'],
        'max': 1,
      });
    },
  );

  test(
    'creates unknown kinds and merges existing user ontology data',
    () async {
      await storage.writeText(
        userPath,
        jsonEncode({
          'schema': 1,
          'id': 'user',
          'extra': {'kept': true},
          'classes': {
            'club': {
              'label': 'Club',
              'fields': ['old'],
            },
            'other': {
              'is_a': 'place',
              'fields': ['address'],
            },
          },
          'slots': {
            'old': {'type': 'date'},
            'other_field': {
              'options': ['a'],
            },
          },
        }),
      );
      await addOntologyField(storage, kind: 'club', key: 'x');
      final user = await readUser();
      expect(user['classes']['club'], {
        'label': 'Club',
        'is_a': 'thing',
        'fields': ['old', 'x'],
      });
      expect(user['classes']['other'], {
        'is_a': 'place',
        'fields': ['address'],
      });
      expect(user['slots']['old'], {'type': 'date'});
      expect(user['slots']['other_field'], {
        'options': ['a'],
      });
      expect(user['extra'], {'kept': true});
    },
  );

  test(
    'does not overwrite malformed or unsupported user ontology files',
    () async {
      await storage.writeText(userPath, 'not json');
      expect(
        await addOntologyField(storage, kind: 'person', key: 'phone'),
        AddFieldStatus.failed,
      );
      expect(await storage.readText(userPath), 'not json');

      const schemaTwo = '{"schema":2}';
      await storage.writeText(userPath, schemaTwo);
      expect(
        await addOntologyField(storage, kind: 'person', key: 'phone'),
        AddFieldStatus.failed,
      );
      expect(await storage.readText(userPath), schemaTwo);
    },
  );

  test('a slot of other kinds lends a new field nothing', () async {
    await storage.writeText(
      '$ontologyDir/pack.json',
      jsonEncode({
        'schema': 1,
        'id': 'pack',
        'classes': {
          'article': {
            'is_a': 'thing',
            'fields': ['url'],
          },
        },
        'slots': {
          'url': {
            'type': 'url',
            'managed': true,
            'label': 'Source',
            'domain': ['article'],
          },
        },
      }),
    );
    expect(
      await addOntologyField(storage, kind: 'person', key: 'url'),
      AddFieldStatus.added,
    );
    final user = await readUser();
    expect(user['slots'].containsKey('url'), isFalse);
    expect(user['slots']['person.url'], <String, dynamic>{});
    final ontology = (await loadOntology(storage)).ontology;
    expect(ontology.isManaged('person', 'url'), isFalse);
    expect(ontology.slotFor('person', 'url')?['type'], isNull);
    expect(ontology.isManaged('article', 'url'), isTrue);
    expect(ontology.slotFor('article', 'url')?['type'], 'url');
    expect(ontology.fieldsFor('person'), contains('url'));
  });

  test('user slot labels override labels from pack documents', () async {
    await storage.writeText(
      '$ontologyDir/pack.json',
      jsonEncode({
        'schema': 1,
        'id': 'pack',
        'slots': {
          'phone': {'label': 'Pack'},
        },
      }),
    );
    await addOntologyField(
      storage,
      kind: 'person',
      key: 'phone',
      label: 'Personal phone',
    );
    final ontology = (await loadOntology(storage)).ontology;
    expect(ontology.slotFor('person', 'phone')?['label'], 'Personal phone');
  });
}

class _NoListing extends LocalVaultStorage {
  _NoListing(super.root);

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) => throw const FileSystemException('Permission denied');
}
