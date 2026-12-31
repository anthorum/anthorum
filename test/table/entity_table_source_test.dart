import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/table/entity_table_source.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/typst_compile.dart';
import '../support/temp_dir.dart';

void main() {
  late Map<String, String> files;
  late EntityTableSource source;
  late List<(String, Map<String, String>)> created;
  late NoteRef? creationResult;
  var calls = 0;

  EntityTableSource makeSource({
    String kind = 'person',
    String? partOfId,
    Ontology? ontology,
    Set<String> packPaths = const {},
  }) => EntityTableSource(
    kind: kind,
    partOfId: partOfId,
    ontology: ontology,
    packPaths: packPaths,
    notes: () => [
      for (final entry in files.entries) scanNote(entry.key, entry.value),
    ],
    mutateNote: (path, mutate) async {
      calls++;
      files[path] = mutate(files[path]!);
      return true;
    },
    createEntity: (name, fields) async {
      created.add((name, Map.of(fields)));
      return creationResult;
    },
  );

  setUp(() {
    files = {
      'notes/ana.typ': replaceNoteHeader(
        '',
        const NoteMetadataDraft(
          id: 'ana',
          title: 'Ana',
          kind: 'person',
          tags: ['lab'],
          properties: {
            'email': 'ana@x.pt',
            'role': 'PhD',
            'part_of': ['proj-1'],
          },
        ),
      ),
      'notes/bruno.typ': replaceNoteHeader(
        '',
        const NoteMetadataDraft(id: 'bruno', title: 'Bruno', kind: 'person'),
      ),
      'notes/acme.typ': replaceNoteHeader(
        '',
        const NoteMetadataDraft(
          id: 'acme',
          title: 'Acme',
          kind: 'organization',
          properties: {'email': 'hi@acme.pt'},
        ),
      ),
    };
    created = [];
    creationResult = null;
    calls = 0;
    source = makeSource();
  });

  // W55.T98 (P30 pass): a note with an empty title showed a blank card.
  test('a note without a title is listed by its file name', () async {
    files['notes/no-title-here.typ'] = replaceNoteHeader(
      '',
      const NoteMetadataDraft(id: 'blank', title: '', kind: 'person'),
    );
    final data = await makeSource().load();
    expect(data.rows.map((row) => row[0]), contains('no-title-here'));
    expect(data.rows.map((row) => row[0]), isNot(contains('')));
  });

  test('a note that could not be written is not a change elsewhere', () async {
    final source = EntityTableSource(
      kind: 'person',
      notes: () => [
        for (final entry in files.entries) scanNote(entry.key, entry.value),
      ],
      mutateNote: (path, mutate) async {
        mutate(files[path]!);
        return false;
      },
      createEntity: (_, _) async => null,
    );
    final row = List.of((await source.load()).rows.first)..[1] = 'new@x.pt';
    expect(
      await source.save(TableChanges(edited: {0: row})),
      SaveResult.failed,
    );
  });

  test('loads entity fields, scalar properties and tags', () async {
    final table = await source.load();
    expect(table.title, 'person');
    expect(table.columns.map((column) => column.name), [
      'Title',
      'email',
      'link',
      'role',
      'part_of',
      'Tags',
    ]);
    expect(table.columns.map((column) => column.readOnly), [
      true,
      false,
      false,
      false,
      false, // Part of is editable; inherited parents are tracked separately.
      true,
    ]);
    // Part of is editable link text, including when its target is unresolved.
    expect(table.rows, [
      ['Ana', 'ana@x.pt', '', 'PhD', '[[proj-1]]', 'lab'],
      ['Bruno', '', '', '', '', ''],
    ]);
    expect(table.canDeleteRows, isFalse);
    expect(table.fixedColumns, isTrue);
    expect(table.readOnly, isFalse);
  });

  test('filters by parent id', () async {
    final table = await makeSource(partOfId: 'proj-1').load();
    // The filtered cell retains explicit link syntax too.
    expect(table.rows, [
      ['Ana', 'ana@x.pt', '', 'PhD', '[[proj-1]]', 'lab'],
    ]);
  });

  test(
    'the parent filter lists children given by id, title or alias',
    () async {
      files = {
        'notes/proj.typ': replaceNoteHeader(
          '',
          const NoteMetadataDraft(
            id: 'proj-1',
            title: 'Thesis project',
            kind: 'project',
            aliases: ['TP'],
          ),
        ),
        for (final (id, title, partOf) in [
          ('p1', 'P1', 'proj-1'),
          ('p2', 'P2', 'Thesis project'),
          ('p3', 'P3', 'tp'),
          ('p4', 'P4', 'other'),
        ])
          'notes/$id.typ': replaceNoteHeader(
            '',
            NoteMetadataDraft(
              id: id,
              title: title,
              kind: 'person',
              properties: {
                'part_of': [partOf],
              },
            ),
          ),
      };

      source = makeSource(partOfId: 'proj-1');
      final table = await source.load();
      final allNotes = [
        for (final entry in files.entries) scanNote(entry.key, entry.value),
      ];

      expect(table.rows.map((row) => row.first), ['P1', 'P2', 'P3']);
      expect(
        table.rows.length,
        childrenByParent(
          allNotes,
        )['proj-1']!.where((note) => note.kind == 'person').length,
      );
    },
  );

  test(
    'the Part of cell shows parent titles, an unknown value as it is',
    () async {
      files['notes/proj.typ'] = replaceNoteHeader(
        '',
        const NoteMetadataDraft(
          id: 'proj-1',
          title: 'Thesis project',
          kind: 'project',
        ),
      );
      files['notes/carla.typ'] = replaceNoteHeader(
        '',
        const NoteMetadataDraft(
          id: 'carla',
          title: 'Carla',
          kind: 'person',
          properties: {
            'part_of': ['proj-1', 'no-such-note'],
          },
        ),
      );

      source = makeSource();
      final data = await source.load();
      final column = data.columns.indexWhere((c) => c.name == 'part_of');

      expect(column, isNot(-1));
      // Resolved parents display as links; unknown targets remain link text.
      expect(
        data.rows.firstWhere((row) => row.first == 'Ana')[column],
        '[[proj-1|Thesis project]]',
      );
      expect(
        data.rows.firstWhere((row) => row.first == 'Carla')[column],
        '[[proj-1|Thesis project]], [[no-such-note]]',
      );
    },
  );

  test(
    'saves an edited property without changing other notes or identity',
    () async {
      final ana = files['notes/ana.typ'];
      final before = scanNote('notes/bruno.typ', files['notes/bruno.typ']!);
      await source.load();
      expect(
        await source.save(
          const TableChanges(
            edited: {
              1: ['Bruno', 'b@x.pt', '', '', '', ''],
            },
          ),
        ),
        SaveResult.saved,
      );
      final bruno = scanNote('notes/bruno.typ', files['notes/bruno.typ']!);
      expect(bruno.properties['email'], 'b@x.pt');
      expect(bruno.title, before.title);
      expect(bruno.kind, before.kind);
      expect(bruno.id, before.id);
      expect(files['notes/ana.typ'], ana);
    },
  );

  test('a value kept in a line of the text can be edited twice', () async {
    files = {
      'notes/ana.typ':
          '${replaceNoteHeader('', const NoteMetadataDraft(id: 'ana', title: 'Ana', kind: 'person'))}\n\norganization:: [[Harbour]]\n',
      'notes/acme.typ': replaceNoteHeader(
        '',
        const NoteMetadataDraft(
          id: 'acme',
          title: 'Acme',
          kind: 'organization',
        ),
      ),
    };
    final table = await source.load();
    final at = table.columns.indexWhere((c) => c.name == 'organization');
    for (final cell in ['[[acme|Acme]]', '[[Harbour]]']) {
      expect(
        await source.save(
          TableChanges(edited: {0: List.of(table.rows.first)..[at] = cell}),
        ),
        SaveResult.saved,
      );
    }
    expect(files['notes/ana.typ'], contains('organization:: [[Harbour]]'));
  });

  test('saves consecutive edits', () async {
    await source.load();
    expect(
      await source.save(
        const TableChanges(
          edited: {
            1: ['Bruno', 'b@x.pt', '', '', '', ''],
          },
        ),
      ),
      SaveResult.saved,
    );
    expect(
      await source.save(
        const TableChanges(
          edited: {
            1: ['Bruno', 'new@x.pt', '', '', '', ''],
          },
        ),
      ),
      SaveResult.saved,
    );
    expect(
      scanNote(
        'notes/bruno.typ',
        files['notes/bruno.typ']!,
      ).properties['email'],
      'new@x.pt',
    );
  });

  test('detects an edit made after loading', () async {
    await source.load();
    files['notes/bruno.typ'] = replaceNoteProperty(
      files['notes/bruno.typ']!,
      'email',
      'other@x.pt',
    );
    expect(
      await source.save(
        const TableChanges(
          edited: {
            1: ['Bruno', 'b@x.pt', '', '', '', ''],
          },
        ),
      ),
      SaveResult.changedOnDisk,
    );
    expect(
      scanNote(
        'notes/bruno.typ',
        files['notes/bruno.typ']!,
      ).properties['email'],
      'other@x.pt',
    );
  });

  test('creates an entity using only nonempty editable fields', () async {
    creationResult = scanNote(
      'notes/carla.typ',
      replaceNoteHeader(
        '',
        const NoteMetadataDraft(id: 'carla', title: 'Carla', kind: 'person'),
      ),
    );
    await source.load();
    expect(
      await source.save(
        const TableChanges(
          added: [
            ['Carla', 'c@x.pt', '', '', '', ''],
          ],
        ),
      ),
      SaveResult.saved,
    );
    // Map == is identity, so compare the record's parts.
    expect(created.single.$1, 'Carla');
    expect(created.single.$2, {'email': 'c@x.pt'});
  });

  test('fails when creation returns null', () async {
    await source.load();
    expect(
      await source.save(
        const TableChanges(
          added: [
            ['Carla', 'c@x.pt', '', '', '', ''],
          ],
        ),
      ),
      SaveResult.failed,
    );
    // Map == is identity, so compare the record's parts.
    expect(created.single.$1, 'Carla');
    expect(created.single.$2, {'email': 'c@x.pt'});
  });

  test('rejects a new row without a title', () async {
    await source.load();
    expect(
      await source.save(
        const TableChanges(
          added: [
            ['', 'c@x.pt', '', '', '', ''],
          ],
        ),
      ),
      SaveResult.failed,
    );
    expect(created, isEmpty);
  });

  test('rejects deletions and does not offer a copy', () async {
    await source.load();
    expect(
      await source.save(const TableChanges(deleted: {0})),
      SaveResult.failed,
    );
    expect(await source.saveCopy(const TableChanges()), isNull);
  });

  test('shows list properties as multi-select cells', () async {
    files = {
      'notes/keywords.typ': replaceNoteHeader(
        '',
        const NoteMetadataDraft(
          id: 'keywords',
          title: 'Keywords',
          kind: 'person',
          properties: {
            'keywords': ['a', 'b'],
          },
        ),
      ),
    };
    final table = await makeSource().load();
    final index = table.columns.indexWhere(
      (column) => column.name == 'keywords',
    );
    expect(table.columns[index].type, ColumnType.multiSelect);
    expect(table.columns[index].multiple, isTrue);
    expect(table.rows.single[index], 'a, b');
  });

  test('keeps scalar property types', () async {
    files = {
      'notes/scalars.typ': replaceNoteHeader(
        '',
        const NoteMetadataDraft(
          id: 'scalars',
          title: 'Scalars',
          kind: 'person',
          properties: {'price': 12.5, 'ok': true},
        ),
      ),
    };
    final table = await makeSource().load();
    final price = table.columns.indexWhere((column) => column.name == 'price');
    final ok = table.columns.indexWhere((column) => column.name == 'ok');
    expect(table.columns[price].type, ColumnType.number);
    expect(table.columns[ok].type, ColumnType.checkbox);
    expect(table.rows.single[price], '12.5');
    expect(table.rows.single[ok], 'true');
  });

  test(
    'uses ontology slots for types, links, options, and managed fields',
    () async {
      final ontology = Ontology([
        kCoreOntology,
        {
          'classes': {
            'gadget': {
              'is_a': 'thing',
              'fields': ['tier', 'owner', 'members', 'id_tag'],
            },
          },
          'slots': {
            'tier': {
              'options': ['a', 'b'],
              'max': 1,
            },
            'owner': {'type': 'entity', 'range': 'organization', 'max': 1},
            'members': {'type': 'entity', 'range': 'person'},
            'id_tag': {'managed': true},
          },
        },
      ]);
      files = {
        'notes/gadget.typ': replaceNoteHeader(
          '',
          const NoteMetadataDraft(
            id: 'gadget',
            title: 'Gadget',
            kind: 'gadget',
            properties: {
              'tier': 'a',
              'owner': '[[Acme]]',
              'members': ['[[Ana]]', '[[Bo]]'],
            },
          ),
        ),
      };
      final table = await makeSource(kind: 'gadget', ontology: ontology).load();
      TableColumn column(String name) =>
          table.columns.singleWhere((c) => c.name == name);
      String cell(String name) =>
          table.rows.single[table.columns.indexOf(column(name))];
      expect(column('tier').type, ColumnType.select);
      expect(column('tier').options, containsAll(['a', 'b']));
      expect(column('owner').type, ColumnType.entity);
      expect(column('owner').range, 'organization');
      expect(column('owner').multiple, isFalse);
      // No matching notes exist here, so unresolved links stay in link form.
      expect(cell('owner'), '[[Acme]]');
      expect(column('members').type, ColumnType.entity);
      expect(column('members').multiple, isTrue);
      expect(cell('members'), '[[Ana]], [[Bo]]');
      expect(column('id_tag').readOnly, isTrue);
    },
  );

  test('returns source paths and no locked rows', () async {
    final table = await source.load();
    expect(table.rowPaths, ['notes/ana.typ', 'notes/bruno.typ']);
    expect(table.lockedRows, isEmpty);
  });

  test('uses core article columns and types by default', () async {
    files = {
      'articles/a.typ': replaceNoteHeader(
        '',
        const NoteMetadataDraft(
          id: 'article',
          title: 'A',
          kind: 'article',
          properties: {'status': 'unread', 'url': 'https://a.org/x'},
        ),
      ),
    };
    final table = await makeSource(kind: 'article').load();
    expect(table.columns.map((column) => column.name).take(6), [
      'Title',
      'status',
      'relevance',
      'rating',
      'finished',
      'url',
    ]);
    final status = table.columns.singleWhere(
      (column) => column.name == 'status',
    );
    final url = table.columns.singleWhere((column) => column.name == 'url');
    expect(status.type, ColumnType.select);
    expect(url.type, ColumnType.url);
    expect(url.readOnly, isTrue);
    expect(status.readOnly, isFalse);
    expect(table.readOnly, isFalse);
  });

  test('does not expose secret properties as columns', () async {
    files = {
      'notes/secrets.typ': replaceNoteHeader(
        '',
        const NoteMetadataDraft(
          id: 'secrets',
          title: 'Secrets',
          kind: 'person',
          properties: {'password': 'x', 'login_name': 'y', 'role': 'z'},
        ),
      ),
    };
    final table = await makeSource().load();
    final names = table.columns.map((column) => column.name).toList();
    expect(names, contains('role'));
    expect(names, isNot(contains('password')));
    expect(names, isNot(contains('login_name')));
  });

  group('typed writes', () {
    List<String> edit(TableData table, int row, String name, String value) {
      final values = List<String>.of(table.rows[row]);
      values[table.columns.indexWhere((column) => column.name == name)] = value;
      return values;
    }

    testWidgets('writes scalar types and lists in stored form', (tester) async {
      files = {
        'notes/a.typ': replaceNoteHeader(
          '',
          const NoteMetadataDraft(
            id: 'a',
            title: 'A',
            kind: 'person',
            properties: {
              'price': 12.5,
              'rating': '4',
              'ok': true,
              'yes': 'yes',
              'keywords': ['a', 'b'],
              'email': 'a@x',
            },
          ),
        ),
      };
      final s = makeSource();
      final table = await s.load();
      final row = List<String>.of(table.rows.single);
      for (final (name, value) in [
        ('price', '13'),
        ('rating', '5'),
        ('ok', 'false'),
        ('yes', 'no'),
        ('keywords', 'a, b, c'),
      ]) {
        row[table.columns.indexWhere((c) => c.name == name)] = value;
      }
      expect(await s.save(TableChanges(edited: {0: row})), SaveResult.saved);
      final text = files['notes/a.typ']!;
      expect(text, contains('"price": 13'));
      expect(text, isNot(contains('"price": "13"')));
      expect(text, contains('"rating": "5"'));
      expect(text, contains('"ok": false'));
      expect(text, contains('"yes": "no"'));
      expect(text, contains('"keywords": ("a", "b", "c",)'));
      await expectTypstCompiles(tester, text);
    });

    test('clears a property and encodes entity links', () async {
      final ontology = Ontology([
        kCoreOntology,
        {
          'classes': {
            'gadget': {
              'is_a': 'thing',
              'fields': ['owner', 'members', 'email'],
            },
          },
          'slots': {
            'owner': {'type': 'entity', 'range': 'organization', 'max': 1},
            'members': {'type': 'entity', 'range': 'person'},
          },
        },
      ]);
      files = {
        'notes/g.typ': replaceNoteHeader(
          '',
          const NoteMetadataDraft(
            id: 'g',
            title: 'G',
            kind: 'gadget',
            properties: {
              'owner': '[[Old]]',
              'members': ['[[Old]]'],
              'email': 'x',
            },
          ),
        ),
      };
      final s = makeSource(kind: 'gadget', ontology: ontology);
      final table = await s.load();
      final row = List<String>.of(table.rows.single);
      // Plain text is one entity link, so edit with explicit link text.
      row[table.columns.indexWhere((c) => c.name == 'owner')] = '[[Acme]]';
      row[table.columns.indexWhere((c) => c.name == 'members')] =
          '[[Ana]], [[Bo]]';
      row[table.columns.indexWhere((c) => c.name == 'email')] = '';
      expect(await s.save(TableChanges(edited: {0: row})), SaveResult.saved);
      expect(files['notes/g.typ'], contains('"owner": "[[Acme]]"'));
      expect(
        files['notes/g.typ'],
        contains('"members": ("[[Ana]]", "[[Bo]]",)'),
      );
      expect(files['notes/g.typ'], isNot(contains('"email"')));
    });

    test(
      'uses one mutate per changed row and detects row conflicts atomically',
      () async {
        final table = await source.load();
        final row = List<String>.of(table.rows[0]);
        row[table.columns.indexWhere((c) => c.name == 'email')] = 'new@x';
        row[table.columns.indexWhere((c) => c.name == 'role')] = 'new role';
        final changed = replaceNoteProperty(
          files['notes/ana.typ']!,
          'role',
          'external',
        );
        files['notes/ana.typ'] = changed;
        expect(
          await source.save(TableChanges(edited: {0: row})),
          SaveResult.changedOnDisk,
        );
        expect(files['notes/ana.typ'], changed);
        expect(calls, 1);
      },
    );

    test(
      'calls mutate once for each changed row and skips unchanged rows',
      () async {
        final table = await source.load();
        final ana = List<String>.of(table.rows[0]);
        ana[table.columns.indexWhere((c) => c.name == 'email')] = 'a@x';
        ana[table.columns.indexWhere((c) => c.name == 'role')] = 'new role';
        ana[table.columns.indexWhere((c) => c.name == 'link')] = 'https://a';
        final bruno = List<String>.of(table.rows[1]);
        bruno[table.columns.indexWhere((c) => c.name == 'email')] = 'b@x';
        calls = 0;
        expect(
          await source.save(TableChanges(edited: {0: ana, 1: bruno})),
          SaveResult.saved,
        );
        expect(calls, 2);
        calls = 0;
        expect(
          await source.save(TableChanges(edited: {0: ana})),
          SaveResult.saved,
        );
        expect(calls, 0);
      },
    );

    test(
      'does not conflict on an unchanged list when editing another field',
      () async {
        files = {
          'notes/a.typ': replaceNoteHeader(
            '',
            const NoteMetadataDraft(
              id: 'a',
              title: 'A',
              kind: 'person',
              properties: {
                'keywords': ['a', 'b'],
                'email': 'old',
              },
            ),
          ),
        };
        final s = makeSource();
        final table = await s.load();
        final row = edit(table, 0, 'email', 'new');
        expect(await s.save(TableChanges(edited: {0: row})), SaveResult.saved);
      },
    );

    test('detects a conflict on an edited list property', () async {
      files = {
        'notes/a.typ': replaceNoteHeader(
          '',
          const NoteMetadataDraft(
            id: 'a',
            title: 'A',
            kind: 'person',
            properties: {
              'keywords': ['a', 'b'],
            },
          ),
        ),
      };
      final s = makeSource();
      final table = await s.load();
      final row = edit(table, 0, 'keywords', 'a, b, c');
      files['notes/a.typ'] = replaceNoteProperty(
        files['notes/a.typ']!,
        'keywords',
        ['external'],
      );
      final changed = files['notes/a.typ'];
      expect(
        await s.save(TableChanges(edited: {0: row})),
        SaveResult.changedOnDisk,
      );
      expect(files['notes/a.typ'], changed);
    });

    test('articles allow editable fields and ignore managed fields', () async {
      files = {
        'articles/a.typ': replaceNoteHeader(
          '',
          const NoteMetadataDraft(
            id: 'a',
            title: 'A',
            kind: 'article',
            properties: {'status': 'unread', 'url': 'https://a.org'},
          ),
        ),
      };
      final s = makeSource(kind: 'article');
      final table = await s.load();
      final before = files['articles/a.typ'];
      final row = edit(table, 0, 'url', 'https://new.org');
      expect(await s.save(TableChanges(edited: {0: row})), SaveResult.saved);
      expect(calls, 0);
      expect(files['articles/a.typ'], before);
      row[table.columns.indexWhere((c) => c.name == 'status')] = 'read';
      expect(await s.save(TableChanges(edited: {0: row})), SaveResult.saved);
      expect(calls, 1);
      expect(files['articles/a.typ'], contains('"status": "read"'));
      expect(files['articles/a.typ'], contains('"url": "https://a.org"'));
    });

    test('reports locked rows', () async {
      files = {
        'ext/x.typ': replaceNoteHeader(
          '',
          const NoteMetadataDraft(id: 'x', title: 'X', kind: 'person'),
        ),
      };
      final table = await makeSource().load();
      expect(table.lockedRows, {0: 'ext'});
    });

    test(
      'locks external, installed pack, and openlabtwin rows before saving',
      () async {
        files = {
          'ext/x.typ': replaceNoteHeader(
            '',
            const NoteMetadataDraft(id: 'x', title: 'A', kind: 'person'),
          ),
          'notes/p.typ': replaceNoteHeader(
            '',
            const NoteMetadataDraft(id: 'p', title: 'B', kind: 'person'),
          ),
          'notes/o.typ': replaceNoteHeader(
            '',
            const NoteMetadataDraft(
              id: 'o',
              title: 'C',
              kind: 'person',
              properties: {'source': 'openlabtwin'},
            ),
          ),
          'notes/u.typ': replaceNoteHeader(
            '',
            const NoteMetadataDraft(id: 'u', title: 'D', kind: 'person'),
          ),
        };
        final s = makeSource(packPaths: {'notes/p.typ'});
        final table = await s.load();
        expect(table.lockedRows, {0: 'ext', 1: 'pack', 2: 'openlabtwin'});
        expect(table.isLocked(0), isTrue);
        expect(table.isLocked(3), isFalse);
        final lockedEdit = edit(table, 0, 'email', 'blocked@x');
        final unlockedEdit = edit(table, 3, 'email', 'also-blocked@x');
        final before = Map<String, String>.of(files);
        expect(
          await s.save(TableChanges(edited: {0: lockedEdit, 3: unlockedEdit})),
          SaveResult.readOnly,
        );
        expect(calls, 0);
        expect(files, before);
      },
    );

    test('installedPackPaths reads installed module files', () async {
      final root = await Directory.systemTemp.createTemp('pack_paths_');
      addTearDown(() => deleteTempDir(root));
      final modules = Directory('${root.path}/_system/modules')
        ..createSync(recursive: true);
      File(
        '${modules.path}/p1.json',
      ).writeAsStringSync('{"files":{"notes/a.typ":"h1","notes/b.typ":"h2"}}');
      File(
        '${modules.path}/p2.json',
      ).writeAsStringSync('{"files":{"notes/c.typ":"h3"}}');
      expect(await installedPackPaths(LocalVaultStorage(root)), {
        'notes/a.typ',
        'notes/b.typ',
        'notes/c.typ',
      });
    });

    test(
      'installedPackPaths tolerates missing folder and corrupt records',
      () async {
        final root = await Directory.systemTemp.createTemp('pack_paths_empty_');
        addTearDown(() => deleteTempDir(root));
        expect(await installedPackPaths(LocalVaultStorage(root)), isEmpty);
        final modules = Directory('${root.path}/_system/modules')
          ..createSync(recursive: true);
        File('${modules.path}/broken.json').writeAsStringSync('{broken');
        expect(await installedPackPaths(LocalVaultStorage(root)), isEmpty);
        // The files a record cut short still names stay locked.
        File(
          '${modules.path}/short.json',
        ).writeAsStringSync('{"files":{"notes/a.typ":"h1","notes/b.typ":');
        expect(await installedPackPaths(LocalVaultStorage(root)), {
          'notes/a.typ',
          'notes/b.typ',
        });
      },
    );
  });

  group('link cells', () {
    test('resolves entity links to ids and live titles', () async {
      final ontology = Ontology([
        kCoreOntology,
        {
          'slots': {
            'organization': {'type': 'entity', 'range': 'organization'},
          },
          'classes': {
            'person': {
              'fields': ['organization'],
            },
          },
        },
      ]);
      files = {
        'notes/acme.typ': replaceNoteHeader(
          '',
          const NoteMetadataDraft(
            id: 'org1',
            title: 'Acme',
            kind: 'organization',
          ),
        ),
        'notes/beta.typ': replaceNoteHeader(
          '',
          const NoteMetadataDraft(
            id: 'org2',
            title: 'Beta, Inc.',
            kind: 'organization',
          ),
        ),
        for (final (id, title, properties)
            in <(String, String, Map<String, Object>)>[
              (
                'ana',
                'Ana',
                {
                  'organization': ['[[org1|Old label]]'],
                },
              ),
              (
                'bo',
                'Bo',
                {
                  'organization': ['[[Acme]]', 'Beta, Inc.'],
                },
              ),
              (
                'cy',
                'Cy',
                {
                  'organization': ['org2'],
                },
              ),
              (
                'di',
                'Di',
                {
                  'organization': ['[[Nobody]]'],
                },
              ),
              ('ed', 'Ed', {}),
            ])
          'notes/$id.typ': replaceNoteHeader(
            '',
            NoteMetadataDraft(
              id: id,
              title: title,
              kind: 'person',
              properties: properties,
            ),
          ),
      };

      final table = await makeSource(ontology: ontology).load();
      final organizationColumn = table.columns.singleWhere(
        (column) => column.name == 'organization',
      );
      final index = table.columns.indexOf(organizationColumn);
      String cell(String title) =>
          table.rows.singleWhere((row) => row.first == title)[index];

      expect(cell('Ana'), '[[org1|Acme]]');
      expect(cell('Bo'), '[[org1|Acme]], [[org2|Beta, Inc.]]');
      expect(cell('Cy'), '[[org2|Beta, Inc.]]');
      expect(cell('Di'), '[[Nobody]]');
      expect(cell('Ed'), '');
      expect(entityDisplay(cell('Bo')), 'Acme, Beta, Inc.');
      expect(organizationColumn.type, ColumnType.entity);
      expect(organizationColumn.readOnly, isFalse);
    });
  });
  group('saving link cells', () {
    late Ontology ontology;

    setUp(() {
      ontology = Ontology([
        kCoreOntology,
        {
          'slots': {
            'organization': {'type': 'entity', 'range': 'organization'},
          },
          'classes': {
            'person': {
              'fields': ['organization'],
            },
          },
        },
      ]);
      files = {
        'notes/acme.typ': replaceNoteHeader(
          '',
          const NoteMetadataDraft(
            id: 'org1',
            title: 'Acme',
            kind: 'organization',
          ),
        ),
        'notes/beta.typ': replaceNoteHeader(
          '',
          const NoteMetadataDraft(
            id: 'org2',
            title: 'Beta, Inc.',
            kind: 'organization',
          ),
        ),
        for (final (id, title, properties)
            in <(String, String, Map<String, Object>)>[
              (
                'ana',
                'Ana',
                {
                  'organization': ['[[org1|Old label]]'],
                },
              ),
              (
                'bo',
                'Bo',
                {
                  'organization': ['[[Acme]]', 'Beta, Inc.'],
                },
              ),
              (
                'cy',
                'Cy',
                {
                  'organization': ['org2'],
                },
              ),
              (
                'di',
                'Di',
                {
                  'organization': ['[[Nobody]]'],
                },
              ),
              ('ed', 'Ed', {}),
            ])
          'notes/$id.typ': replaceNoteHeader(
            '',
            NoteMetadataDraft(
              id: id,
              title: title,
              kind: 'person',
              properties: properties,
            ),
          ),
      };
      source = makeSource(ontology: ontology);
    });

    List<String> edit(TableData table, int row, String field, String value) {
      final values = List<String>.of(table.rows[row]);
      values[table.columns.indexWhere((column) => column.name == field)] =
          value;
      return values;
    }

    testWidgets('adds a stored link without changing other lines', (
      tester,
    ) async {
      files['notes/ed.typ'] = files['notes/ed.typ']!.replaceFirst(
        '  properties: (:),\n',
        '',
      );
      final table = await source.load();
      final row = table.rows.indexWhere((row) => row.first == 'Ed');
      final before = files['notes/ed.typ']!;
      expect(
        await source.save(
          TableChanges(
            edited: {row: edit(table, row, 'organization', '[[org1|Acme]]')},
          ),
        ),
        SaveResult.saved,
      );
      final after = files['notes/ed.typ']!;
      expect(scanNote('notes/ed.typ', after).properties['organization'], [
        '[[org1|Acme]]',
      ]);
      final propertyLines = RegExp(
        r'^.*"organization".*\n',
        multiLine: true,
      ).allMatches(after).toList();
      expect(propertyLines, hasLength(1));
      final line = propertyLines.single;
      expect(after.replaceRange(line.start, line.end, ''), before);
      await expectTypstCompiles(tester, after);
    });

    test('stores multiple links including a comma in a label', () async {
      final table = await source.load();
      final row = table.rows.indexWhere((row) => row.first == 'Ana');
      expect(
        await source.save(
          TableChanges(
            edited: {
              row: edit(
                table,
                row,
                'organization',
                '[[org1|Acme]], [[org2|Beta, Inc.]]',
              ),
            },
          ),
        ),
        SaveResult.saved,
      );
      expect(
        scanNote(
          'notes/ana.typ',
          files['notes/ana.typ']!,
        ).properties['organization'],
        // The link that was there stays as it was written.
        ['[[org1|Old label]]', '[[org2|Beta, Inc.]]'],
      );
    });

    // Family > partners holds "[[id|Name]] married 1998, divorced 2015".
    test('a new link keeps the words behind the others', () async {
      const held = '[[org1|Acme]] married 1998, divorced 2015';
      files['notes/ana.typ'] = replaceNoteProperty(
        files['notes/ana.typ']!,
        'organization',
        [held],
      );
      Object? stored() => scanNote(
        'notes/ana.typ',
        files['notes/ana.typ']!,
      ).properties['organization'];
      Future<void> save(String Function(String cell) change) async {
        final table = await source.load();
        final row = table.rows.indexWhere((row) => row.first == 'Ana');
        final at = table.columns.indexWhere((c) => c.name == 'organization');
        final edited = edit(
          table,
          row,
          'organization',
          change(table.rows[row][at]),
        );
        expect(
          await source.save(TableChanges(edited: {row: edited})),
          SaveResult.saved,
        );
      }

      await save((cell) => '$cell, [[org2|Beta, Inc.]]');
      expect(stored(), [held, '[[org2|Beta, Inc.]]']);
      await save((cell) => cell.replaceFirst(', [[org2|Beta, Inc.]]', ''));
      expect(stored(), [held]);
    });

    test('clearing a link cell removes the property', () async {
      final table = await source.load();
      final row = table.rows.indexWhere((row) => row.first == 'Ana');
      expect(
        await source.save(
          TableChanges(edited: {row: edit(table, row, 'organization', '')}),
        ),
        SaveResult.saved,
      );
      expect(
        scanNote(
          'notes/ana.typ',
          files['notes/ana.typ']!,
        ).properties.containsKey('organization'),
        isFalse,
      );
    });

    test('detects an outside edit to a link cell', () async {
      final table = await source.load();
      final row = table.rows.indexWhere((row) => row.first == 'Ana');
      files['notes/ana.typ'] = replaceNoteProperty(
        files['notes/ana.typ']!,
        'organization',
        ['[[org2|Beta, Inc.]]'],
      );
      final outside = files['notes/ana.typ']!;
      expect(
        await source.save(
          TableChanges(
            edited: {
              row: edit(
                table,
                row,
                'organization',
                '[[org1|Acme]], [[org2|Beta, Inc.]]',
              ),
            },
          ),
        ),
        SaveResult.changedOnDisk,
      );
      expect(files['notes/ana.typ'], outside);
      expect(scanNote('notes/ana.typ', outside).properties['organization'], [
        '[[org2|Beta, Inc.]]',
      ]);
    });

    test('preserves an unchanged link when another field changes', () async {
      files['notes/ana.typ'] = replaceNoteProperty(
        files['notes/ana.typ']!,
        'email',
        'old@example.com',
      );
      final table = await source.load();
      final row = table.rows.indexWhere((row) => row.first == 'Ana');
      final before = files['notes/ana.typ']!;
      final organizationLine = before
          .split('\n')
          .singleWhere((line) => line.contains('"organization"'));
      expect(organizationLine, contains('[[org1|Old label]]'));
      expect(
        await source.save(
          TableChanges(
            edited: {row: edit(table, row, 'email', 'ana@example.com')},
          ),
        ),
        SaveResult.saved,
      );
      expect(
        scanNote('notes/ana.typ', files['notes/ana.typ']!).properties['email'],
        'ana@example.com',
      );
      // The header keeps all properties on one line, so that line changes
      // with the email; the link's own text must stay as it was written.
      expect(
        files['notes/ana.typ']!,
        contains('"organization": ("[[org1|Old label]]",)'),
      );
    });
  });

  group('Part of', () {
    Map<String, String> partOfFiles() {
      String note({
        required String id,
        required String title,
        required String kind,
        Map<String, Object?> properties = const {},
        String? project,
      }) {
        var text = replaceNoteHeader(
          '',
          NoteMetadataDraft(
            id: id,
            title: title,
            kind: kind,
            properties: properties,
          ),
        );
        if (project != null) {
          text = replaceNoteFields(text, {'project': '"$project"'});
        }
        return text;
      }

      return {
        'notes/project.typ': note(
          id: 'proj-1',
          title: 'Thesis project',
          kind: 'project',
        ),
        'notes/lab.typ': note(id: 'lab-1', title: 'Lab', kind: 'project'),
        'notes/ana.typ': note(
          id: 'ana',
          title: 'Ana',
          kind: 'person',
          properties: {
            'part_of': ['proj-1'],
            'email': 'ana@x.pt',
          },
        ),
        'notes/bo.typ': note(
          id: 'bo',
          title: 'Bo',
          kind: 'person',
          properties: {
            'part_of': ['Thesis project'],
          },
        ),
        'notes/cy.typ': note(
          id: 'cy',
          title: 'Cy',
          kind: 'person',
          project: 'lab-1',
        ),
        'notes/di.typ': note(id: 'di', title: 'Di', kind: 'person'),
      };
    }

    EntityTableSource makePartOfSource() {
      files = partOfFiles();
      return makeSource();
    }

    List<String> editCell(TableData table, int row, String name, String value) {
      final result = List<String>.of(table.rows[row]);
      result[table.columns.indexWhere((column) => column.name == name)] = value;
      return result;
    }

    String cell(TableData table, int row, String name) =>
        table.rows[row][table.columns.indexWhere(
          (column) => column.name == name,
        )];

    int rowNamed(TableData table, String title) =>
        table.rows.indexWhere((row) => row.first == title);

    test(
      'loads editable links and marks only inherited parents fixed',
      () async {
        final s = makePartOfSource();
        final data = await s.load();
        final partOf = data.columns.singleWhere(
          (column) => column.name == 'part_of',
        );

        expect(partOf.type, ColumnType.entity);
        expect(partOf.multiple, isTrue);
        expect(partOf.readOnly, isFalse);
        expect(
          cell(data, rowNamed(data, 'Ana'), 'part_of'),
          '[[proj-1|Thesis project]]',
        );
        expect(
          cell(data, rowNamed(data, 'Bo'), 'part_of'),
          '[[proj-1|Thesis project]]',
        );
        expect(cell(data, rowNamed(data, 'Cy'), 'part_of'), '[[lab-1|Lab]]');
        expect(cell(data, rowNamed(data, 'Di'), 'part_of'), '');
        expect(data.fixedLinks[rowNamed(data, 'Cy')]?['part_of'], {'lab-1'});
        for (final name in ['Ana', 'Bo', 'Di']) {
          expect(data.fixedLinks[rowNamed(data, name)]?['part_of'], isNull);
        }
      },
    );

    testWidgets('writes a new parent as a link and compiles', (tester) async {
      final s = makePartOfSource();
      final data = await s.load();
      final before = files['notes/di.typ']!;
      final row = rowNamed(data, 'Di');
      expect(
        await s.save(
          TableChanges(
            edited: {
              row: editCell(data, row, 'part_of', '[[proj-1|Thesis project]]'),
            },
          ),
        ),
        SaveResult.saved,
      );
      final after = files['notes/di.typ']!;
      expect(scanNote('notes/di.typ', after).partOf, ['proj-1']);
      expect(after, contains('"part_of": ("[[proj-1|Thesis project]]",)'));
      expect(removeNoteProperty(after, 'part_of'), before);
      await expectTypstCompiles(tester, after);
    });

    testWidgets('switch-off writes a new parent as a bare id and compiles', (
      tester,
    ) async {
      partOfWritesLinks = false;
      addTearDown(() => partOfWritesLinks = true);
      final s = makePartOfSource();
      final data = await s.load();
      final row = rowNamed(data, 'Di');
      expect(
        await s.save(
          TableChanges(
            edited: {
              row: editCell(data, row, 'part_of', '[[proj-1|Thesis project]]'),
            },
          ),
        ),
        SaveResult.saved,
      );
      final after = files['notes/di.typ']!;
      expect(after, contains('"part_of": ("proj-1",)'));
      await expectTypstCompiles(tester, after);
    });

    testWidgets('adds a parent without replacing the existing parent', (
      tester,
    ) async {
      final s = makePartOfSource();
      final data = await s.load();
      final before = files['notes/ana.typ']!;
      final row = rowNamed(data, 'Ana');
      expect(
        await s.save(
          TableChanges(
            edited: {
              row: editCell(
                data,
                row,
                'part_of',
                '[[proj-1|Thesis project]], [[lab-1|Lab]]',
              ),
            },
          ),
        ),
        SaveResult.saved,
      );
      final after = files['notes/ana.typ']!;
      expect(scanNote('notes/ana.typ', after).partOf, ['proj-1', 'lab-1']);
      expect(replaceNoteProperty(after, 'part_of', ['proj-1']), before);
      await expectTypstCompiles(tester, after);
    });

    testWidgets('removing all explicit parents removes the property', (
      tester,
    ) async {
      final s = makePartOfSource();
      final data = await s.load();
      final before = files['notes/ana.typ']!;
      final row = rowNamed(data, 'Ana');
      expect(
        await s.save(
          TableChanges(edited: {row: editCell(data, row, 'part_of', '')}),
        ),
        SaveResult.saved,
      );
      final after = files['notes/ana.typ']!;
      expect(
        scanNote('notes/ana.typ', after).properties.containsKey('part_of'),
        isFalse,
      );
      // Removing the property must give the same text as removing it from the original.
      expect(after, removeNoteProperty(before, 'part_of'));
      await expectTypstCompiles(tester, after);
    });

    testWidgets('does not copy an inherited parent into the header', (
      tester,
    ) async {
      final s = makePartOfSource();
      final data = await s.load();
      final before = files['notes/cy.typ']!;
      final row = rowNamed(data, 'Cy');
      expect(
        await s.save(
          TableChanges(
            edited: {
              row: editCell(
                data,
                row,
                'part_of',
                '[[lab-1|Lab]], [[proj-1|Thesis project]]',
              ),
            },
          ),
        ),
        SaveResult.saved,
      );
      final after = files['notes/cy.typ']!;
      expect(
        partOfTargets(scanNote('notes/cy.typ', after).properties['part_of']),
        ['proj-1'],
      );
      expect(scanNote('notes/cy.typ', after).project, 'lab-1');
      expect(removeNoteProperty(after, 'part_of'), before);
      await expectTypstCompiles(tester, after);
    });

    testWidgets('emptying an inherited-only cell preserves its source', (
      tester,
    ) async {
      final s = makePartOfSource();
      var data = await s.load();
      final before = files['notes/cy.typ']!;
      final row = rowNamed(data, 'Cy');
      expect(
        await s.save(
          TableChanges(edited: {row: editCell(data, row, 'part_of', '')}),
        ),
        SaveResult.saved,
      );
      final after = files['notes/cy.typ']!;
      final cy = scanNote('notes/cy.typ', after);
      expect(cy.properties.containsKey('part_of'), isFalse);
      expect(cy.project, 'lab-1');
      expect(removeNoteProperty(after, 'part_of'), before);
      await expectTypstCompiles(tester, after);
      data = await s.load();
      expect(cell(data, rowNamed(data, 'Cy'), 'part_of'), '[[lab-1|Lab]]');
    });

    testWidgets('keeps a title parent stored as written on unrelated edits', (
      tester,
    ) async {
      final s = makePartOfSource();
      final data = await s.load();
      final before = files['notes/bo.typ']!;
      final row = rowNamed(data, 'Bo');
      expect(
        await s.save(
          TableChanges(edited: {row: editCell(data, row, 'email', 'bo@x.pt')}),
        ),
        SaveResult.saved,
      );
      final after = files['notes/bo.typ']!;
      expect(after, contains('"part_of": ("Thesis project",)'));
      expect(removeNoteProperty(after, 'email'), before);
      await expectTypstCompiles(tester, after);
    });

    test('detects an outside change to part_of', () async {
      final s = makePartOfSource();
      final data = await s.load();
      final row = rowNamed(data, 'Ana');
      files['notes/ana.typ'] = replaceNoteProperty(
        files['notes/ana.typ']!,
        'part_of',
        ['external'],
      );
      final outside = files['notes/ana.typ']!;
      expect(
        await s.save(
          TableChanges(
            edited: {row: editCell(data, row, 'part_of', '[[lab-1|Lab]]')},
          ),
        ),
        SaveResult.changedOnDisk,
      );
      expect(files['notes/ana.typ'], outside);
    });
  });

  test('rows carry the change time of their notes', () async {
    final source = EntityTableSource(
      kind: 'person',
      notes: () => [
        scanNote(
          'notes/ana.typ',
          replaceNoteHeader(
            '',
            const NoteMetadataDraft(id: 'ana', title: 'Ana', kind: 'person'),
          ),
        ).copyWith(modifiedMillis: 1000),
        scanNote(
          'notes/bo.typ',
          replaceNoteHeader(
            '',
            const NoteMetadataDraft(id: 'bo', title: 'Bo', kind: 'person'),
          ),
        ).copyWith(modifiedMillis: 2000),
        scanNote(
          'notes/cy.typ',
          replaceNoteHeader(
            '',
            const NoteMetadataDraft(id: 'cy', title: 'Cy', kind: 'person'),
          ),
        ),
      ],
      mutateNote: (path, mutate) async => true,
      createEntity: (name, fields) async => null,
    );

    final data = await source.load();
    expect(data.rowModified, [1000, 2000, null]);
    expect(data.rowModified.length, data.rows.length);
  });

  test('a link shows the new name after its page was renamed', () async {
    String page(String id, String title, Map<String, Object?> properties) =>
        replaceNoteHeader(
          '',
          NoteMetadataDraft(
            id: id,
            title: title,
            kind: id == 'lab' ? 'project' : 'person',
            properties: properties,
          ),
        );
    files = {
      'notes/ana.typ': page('ana', 'Ana', {
        'part_of': ['lab'],
      }),
      'notes/lab.typ': page('lab', 'Lab', {}),
    };
    final source = makeSource();
    Future<String> partOf() async {
      final data = await source.load();
      return data.rows.single[data.columns.indexWhere(
        (column) => column.name == 'part_of',
      )];
    }

    expect(await partOf(), '[[lab|Lab]]');
    // Another value changes no link.
    files['notes/ana.typ'] = page('ana', 'Ana', {
      'part_of': ['lab'],
      'email': 'ana@example.org',
    });
    expect(await partOf(), '[[lab|Lab]]');
    files['notes/lab.typ'] = page('lab', 'New lab', {});
    expect(await partOf(), '[[lab|New lab]]');
    files['notes/ana.typ'] = page('ana', 'Ana', {});
    expect(await partOf(), '');
  });
}
