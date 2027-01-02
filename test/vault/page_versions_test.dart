import 'dart:convert';

import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/database/note_persistence.dart';
import 'package:anthorum/nextcloud_sync/conflict_merge.dart';
import 'package:anthorum/page_versions.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/memory_vault.dart';

const _path = 'notes/garden.typ';
const _head = '#show: anthorum.note.with(id: "garden", title: "Garden")\n\n';
const _minute = 60 * 1000;

void main() {
  late AnthorumDatabase database;
  late MemoryVault storage;

  setUp(() {
    database = AnthorumDatabase(NativeDatabase.memory());
    storage = MemoryVault();
  });
  tearDown(() => database.close());

  Future<RevisionData> save(int minute, String body, {String head = _head}) =>
      persistNoteSource(
        database: database,
        path: _path,
        source: '$head$body',
        updatedAtMs: minute * _minute,
      ).then((result) => result.revision);

  Future<List<PageVersion>> list(String now) => listPageVersions(
    database: database,
    storage: storage,
    path: _path,
    now: '$_head$now',
  );

  test('lists versions newest first, with what each changed', () async {
    await save(0, 'Beans\n');
    await save(30, 'Beans\nPeas\nLeeks\n');
    await save(60, 'Beans\nLeeks\n');

    final versions = await list('Beans\nLeeks\n');
    expect(versions.map((v) => v.body), [
      'Beans\nLeeks\n',
      'Beans\nPeas\nLeeks\n',
      'Beans\n',
    ]);
    expect(versionChange(versions[0]), (added: 0, removed: 1));
    expect(versionChange(versions[1]), (added: 2, removed: 0));
    expect(versions[2].before, isNull);
  });

  test(
    'saves within ten minutes are one version, but not lost lines',
    () async {
      await save(0, 'Beans\n');
      await save(2, 'Beans\nPeas\n');
      await save(4, 'Beans\nPeas\nLeeks\n');
      await save(6, 'Beans\n');

      expect((await list('Beans\n')).map((v) => v.body), [
        'Beans\n',
        'Beans\nPeas\nLeeks\n',
      ]);
    },
  );

  test('a save that changed only the details is no version', () async {
    await save(0, 'Beans\n');
    await save(
      30,
      'Beans\n',
      head: '#show: anthorum.note.with(id: "garden", title: "Plot")\n\n',
    );
    expect(await list('Beans\n'), hasLength(1));
  });

  test('old text gets the new name of the helper', () async {
    await save(
      0,
      'See #tylog.ref-note("a")[A]\n',
      head: '#show: tylog.note.with(id: "garden", title: "Garden")\n\n',
    );
    expect((await list('Beans\n')).single.body, contains('#anthorum.ref-note'));
  });

  test('shows both sides of a split', () async {
    final base = await save(0, 'Beans\n');
    await save(30, 'Beans\nPeas\n');
    RevisionData other(String id, String parent, int minute, String body) =>
        RevisionData(
          id: id,
          entityKind: 'node',
          entityId: 'garden',
          parentRevisionId: parent,
          payloadJson: jsonEncode({
            'content': '$_head$body',
            'attributesJson': '{"title":"Garden","kind":"note"}',
          }),
          createdAtMs: minute * _minute,
        );
    Future<void> file(String name, List<RevisionData> rows) =>
        storage.writeText(
          '_system/revisions/$name.json',
          jsonEncode({
            'revision': rows.last.toJson(),
            'history': [
              for (final row in rows.take(rows.length - 1)) row.toJson(),
            ],
          }),
        );
    // One file has a name of its own; the other starts with a known revision.
    await file('note-x', [other('note-x', base.id, 20, 'Beans\nKale\n')]);
    await file(base.id, [base, other('note-y', base.id, 25, 'Beans\nMint\n')]);
    // Not of this page, and one cut short.
    await file('note-z', [
      other('note-z', base.id, 26, 'Else\n').copyWith(entityId: 'else'),
    ]);
    await storage.writeText('_system/revisions/note-cut.json', '{"revi');

    final versions = await list('Beans\nPeas\n');
    expect(
      [for (final v in versions) (v.body, v.split)],
      [
        ('Beans\nPeas\n', false),
        ('Beans\nMint\n', true),
        ('Beans\nKale\n', true),
        ('Beans\n', false),
      ],
    );
    expect(versionChange(versions[1]), (added: 1, removed: 0));
  });

  test('the page before an old version came back stays in the list', () async {
    await save(0, 'Beans\n');
    await save(30, 'Peas\n');
    final now = await database.select(database.revisions).get();
    expect(now, hasLength(2));
    await keepPageVersion(
      database: database,
      path: _path,
      source: '${_head}Peas\n',
    );
    // Within the minute that would otherwise replace the last save.
    await persistNoteSource(
      database: database,
      path: _path,
      source: '${_head}Beans\n',
      updatedAtMs: 30 * _minute + 1000,
    );
    expect((await list('Beans\n')).map((v) => v.body), [
      'Beans\n',
      'Peas\n',
      'Beans\n',
    ]);
  });

  test('keeping writes a text that was never saved here', () async {
    await save(0, 'Beans\n');
    await keepPageVersion(
      database: database,
      path: _path,
      source: '${_head}From another program\n',
    );
    expect(
      (await list('Beans\n')).map((v) => v.body),
      contains('From another program\n'),
    );
  });

  test('a body comes back under the present header', () {
    expect(
      withPageBody(
        '$_head'
            'Peas\n',
        'Beans\n',
      ),
      '$_head'
      'Beans\n',
    );
    expect(
      pageBody('#import "/_system/anthorum.typ" as anthorum\n\nA\n'),
      'A\n',
    );
    expect(pageBody('Only text\n'), 'Only text\n');
    expect(
      withPageBody('#show: anthorum.note.with(id: "a", title: "A")', 'B\n'),
      '#show: anthorum.note.with(id: "a", title: "A")\n\nB\n',
    );
  });

  group('a changed line', () {
    List<List<String>> words(String old, String fresh) {
      final change = changedWords(old, fresh);
      return [
        [for (final w in change.old) old.substring(w.start, w.end)],
        [for (final w in change.fresh) fresh.substring(w.start, w.end)],
      ];
    }

    test('names its words, whole and with accents', () {
      expect(words('Mulch in March, twice.', 'Mulch in early April, twice.'), [
        ['March'],
        ['early April'],
      ]);
      expect(words('Reunião às dez\nSala 2', 'Reunião às onze\nSala 21'), [
        ['dez', '2'],
        ['onze', '21'],
      ]);
      expect(words('Dig the bed', 'Dig the bed now'), [
        <String>[],
        ['now'],
      ]);
    });

    test('with little in common has no words of its own', () {
      expect(words('Tea with Ines', 'Order seeds before February'), [
        <String>[],
        <String>[],
      ]);
    });
  });

  group('moved lines', () {
    List<String> moved(String now, String then) {
      final blocks = conflictBlocks(now, then);
      return [for (final i in movedBlocks(blocks)) blocks[i].text];
    }

    test('are found on both sides', () {
      expect(moved('Beds\nHerbs\nCare\nDig\n', 'Beds\nDig\nHerbs\nCare\n'), [
        'Dig\n',
        'Dig\n',
      ]);
    });

    test('are not lines that went, signs, or other line endings', () {
      expect(moved('Beds\nHerbs\n', 'Beds\nDig\nHerbs\n'), isEmpty);
      expect(moved('a1\nb1\n)\n', ')\na1\nb1\n'), isEmpty);
      expect(moved('Beds\nHerbs\n', 'Beds\r\nHerbs\r\n'), isEmpty);
    });
  });

  group('ticked lines', () {
    String back(String now, String then, bool Function(ConflictBlock) tick) {
      final blocks = conflictBlocks(now, then);
      return bringBackBlocks(blocks, {
        for (final (i, block) in blocks.indexed)
          if (block.side == ConflictSide.remote && tick(block)) i,
      });
    }

    test('come back, and what was added since stays', () {
      expect(
        back(
          'Beds\nHerbs\nSeeds\nCare\n',
          'Beds\nTomatoes\nHerbs\nCare\nWater\n',
          (block) => block.text.contains('Tomatoes'),
        ),
        'Beds\nTomatoes\nHerbs\nSeeds\nCare\n',
      );
      expect(
        back('Beds', 'Beds\nWater', (_) => true).trimRight(),
        'Beds\nWater',
      );
    });

    test('a task the page still has gets its old state, not a twin', () {
      const done = '- #anthorum.task("Dig", id: "t1", status: "done")\n';
      const open = '- #anthorum.task("Dig", id: "t1", status: "todo")\n';
      final text = back(
        'Beds\n${done}Seeds\n',
        'Beds\n${open}Water\n',
        (_) => true,
      );
      expect(text, contains(open));
      expect(text, isNot(contains('status: "done"')));
      expect(text, contains('Seeds\n'));
      expect(text, contains('Water\n'));
      expect('id: "t1"'.allMatches(text), hasLength(1));
    });
  });
}
