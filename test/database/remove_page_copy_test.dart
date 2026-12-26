import 'dart:convert';
import 'dart:io';

import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/database/note_persistence.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../support/temp_dir.dart';

/// Tables a clean-up must leave as they are.
const _kept = [
  'revisions',
  'outbox_entries',
  'sources',
  'source_versions',
  'annotations',
  'chunks',
  'import_jobs',
  'import_items',
  'edges',
];

/// Metadata rows but those of the clean-up itself.
const _keptMetadata =
    'SELECT * FROM database_metadata WHERE key NOT IN '
    "('node_projection_complete_revision', 'page-copy-space') ORDER BY key";

/// Node rows that something refers to.
const _keptNodes =
    'SELECT * FROM nodes WHERE id IN ('
    "SELECT entity_id FROM revisions WHERE entity_kind = 'node' "
    'UNION SELECT from_node_id FROM edges '
    'UNION SELECT to_node_id FROM edges '
    'UNION SELECT target_node_id FROM import_items '
    'WHERE target_node_id IS NOT NULL) ORDER BY id';

Future<List<String>> _rows(AnthorumDatabase db, String sql) async => [
  for (final row in await db.customSelect(sql).get()) '${row.data}',
];

Future<Map<String, List<String>>> _state(AnthorumDatabase db) async => {
  for (final table in _kept)
    table: await _rows(db, 'SELECT * FROM $table ORDER BY rowid'),
  'metadata': await _rows(db, _keptMetadata),
  'nodes': await _rows(db, _keptNodes),
};

Future<int> _count(AnthorumDatabase db, String sql) async =>
    (await db.customSelect('SELECT COUNT(*) AS c FROM $sql').getSingle())
        .read<int>('c');

Future<int> _nodeCount(AnthorumDatabase db) => _count(db, 'nodes');

Future<bool> _hasCopy(AnthorumDatabase db) async =>
    await _count(db, "sqlite_master WHERE name = 'node_search_fts'") == 1;

Future<bool> _hasMark(AnthorumDatabase db) async =>
    await db.readMetadata('page-copy-space') != null;

/// What an older version wrote for [count] pages that have no history here.
Future<void> _makeCopy(AnthorumDatabase db, {int count = 1200}) async {
  await db.customStatement(
    'CREATE VIRTUAL TABLE IF NOT EXISTS node_search_fts USING fts5('
    'node_id UNINDEXED, title, content, attributes, '
    "tokenize = 'unicode61 remove_diacritics 2')",
  );
  final text = 'word ' * 200;
  await db.transaction(() async {
    for (var i = 0; i < count; i++) {
      final id = 'copy-${'$i'.padLeft(5, '0')}';
      await db.customStatement(
        'INSERT OR IGNORE INTO nodes(id, type, title, content, '
        "created_at_ms, updated_at_ms) VALUES (?, 'note', ?, ?, 1, 1)",
        [id, id, text],
      );
    }
    await db.customStatement(
      'INSERT INTO node_search_fts(node_id, title, content, attributes) '
      'SELECT id, title, content, attributes_json FROM nodes',
    );
  });
  await db.writeMetadata('node_projection_complete_revision', '0');
}

/// The whole state of an older version, with something in every table.
Future<void> _fill(AnthorumDatabase db) async {
  // A page with a history, and a draft that an older version marked.
  final saved = await persistNoteSource(
    database: db,
    path: 'notes/a.typ',
    source: '#show: tylog.note.with(id: "a", title: "A")\nfirst',
    updatedAtMs: 100,
  );
  await db.customStatement(
    'INSERT INTO derived_invalidations(revision_id, created_at_ms) '
    'VALUES (?, 100)',
    [saved.revision.id],
  );
  for (final id in ['edge-from', 'edge-to', 'imported']) {
    await db.customStatement(
      'INSERT INTO nodes(id, type, title, content, created_at_ms, '
      "updated_at_ms) VALUES (?, 'note', ?, 'text', 1, 1)",
      [id, id],
    );
  }
  for (final sql in [
    'INSERT INTO edges(id, from_node_id, to_node_id, type, created_at_ms, '
        "updated_at_ms) VALUES ('e', 'edge-from', 'edge-to', 'link', 1, 1)",
    'INSERT INTO import_jobs(id, source_kind, source_fingerprint, status, '
        'total_count, created_at_ms, updated_at_ms) '
        "VALUES ('job', 'logseq', 'sha', 'running', 2, 1, 1)",
    'INSERT INTO import_items(job_id, source_path, state, target_node_id, '
        "updated_at_ms) VALUES ('job', 'a.md', 'written', 'imported', 1)",
    // No node: a NULL must not stop the others from going.
    'INSERT INTO import_items(job_id, source_path, state, updated_at_ms) '
        "VALUES ('job', 'b.md', 'pending', 1)",
  ]) {
    await db.customStatement(sql);
  }
  await db.customStatement(
    'INSERT INTO sources(id, kind, title, created_at_ms, updated_at_ms) '
    "VALUES ('source', 'pdf', 'A', 1, 1)",
  );
  await db.customStatement(
    'INSERT INTO source_versions(id, source_id, sha256, status, pages_json, '
    "created_at_ms) VALUES ('v', 'source', 'x', 'extracted', '[]', 1)",
  );
  await db.saveAnnotation(
    id: 'mark',
    sourceVersionId: 'v',
    page: 1,
    startOffset: 0,
    endOffset: 1,
    quote: 'q',
    context: 'c',
    createdAtMs: 1,
    updatedAtMs: 1,
  );
  await db.customStatement(
    'INSERT INTO chunks(id, source_version_id, start_offset, end_offset, '
    'content, sha256, status, embedding_model, embedding) '
    "VALUES ('c', 'v', 0, 1, 'x', 'x', 'complete', 'model', x'00010203')",
  );
  await _makeCopy(db);
}

void main() {
  late AnthorumDatabase db;

  setUp(() => db = AnthorumDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('removes the copy and leaves everything else', () async {
    await _fill(db);
    final before = await _state(db);
    expect(before['nodes'], hasLength(4));
    for (final rows in before.values) {
      expect(rows, isNotEmpty);
    }

    expect(await db.removePageCopy(), isTrue);

    expect(await _state(db), before);
    expect(await _nodeCount(db), 4);
    expect(await _hasCopy(db), isFalse);
    expect(await _hasMark(db), isFalse);
    expect(await db.readMetadata('node_projection_complete_revision'), isNull);
    expect(await db.select(db.derivedInvalidations).get(), isEmpty);
    expect(
      (await db.customSelect('PRAGMA user_version').getSingle()).data.values,
      [9],
    );
  });

  test('a stopped clean-up goes on at the next call', () async {
    await _fill(db);
    final before = await _state(db);
    final all = await _nodeCount(db);
    var asked = 0;

    expect(await db.removePageCopy(isCancelled: () => asked++ > 0), isFalse);

    final left = await _nodeCount(db);
    expect(left, lessThan(all));
    expect(left, greaterThan(4));
    expect(await _hasCopy(db), isTrue);

    expect(await db.removePageCopy(), isTrue);
    expect(await _nodeCount(db), 4);
    expect(await _hasCopy(db), isFalse);
    expect(await _state(db), before);
  });

  test('a stop before VACUUM leaves a mark for the next call', () async {
    await _makeCopy(db, count: 10);
    // One batch: asked before it, before the empty one and before VACUUM.
    var asked = 0;

    expect(await db.removePageCopy(isCancelled: () => asked++ > 1), isFalse);
    expect(await _hasCopy(db), isFalse);
    expect(await _hasMark(db), isTrue);

    expect(await db.removePageCopy(), isTrue);
    expect(await _hasMark(db), isFalse);
  });

  test('a second call does nothing', () async {
    await _fill(db);
    await db.removePageCopy();
    final before = await _state(db);
    final changes = await _rows(db, 'SELECT total_changes()');

    expect(await db.removePageCopy(), isFalse);

    expect(await _rows(db, 'SELECT total_changes()'), changes);
    expect(await _state(db), before);
  });

  test('a copy an older version made again is removed again', () async {
    await _fill(db);
    await db.removePageCopy();
    await _makeCopy(db);

    expect(await db.removePageCopy(), isTrue);
    expect(await _nodeCount(db), 4);
    expect(await _hasCopy(db), isFalse);
  });

  test('pages are saved afterwards, over an old draft too', () async {
    await _fill(db);
    await db.removePageCopy();
    // A row an older version would still hold for the draft being replaced.
    await db.customStatement(
      'INSERT INTO derived_invalidations(revision_id, created_at_ms) '
      "SELECT id, 100 FROM revisions WHERE entity_id = 'a'",
    );

    final second = await persistNoteSource(
      database: db,
      path: 'notes/a.typ',
      source: '#show: tylog.note.with(id: "a", title: "A")\nsecond',
      updatedAtMs: 101,
    );

    expect(second.revision.parentRevisionId, isNull);
    expect(await db.select(db.revisions).get(), hasLength(1));
    expect(await db.select(db.derivedInvalidations).get(), isEmpty);
    await persistNoteSource(
      database: db,
      path: 'notes/new.typ',
      source: '#show: tylog.note.with(id: "new", title: "New")\ntext',
    );
    expect(await db.select(db.revisions).get(), hasLength(2));
    expect(await _hasCopy(db), isFalse);
  });

  test('the file gets smaller', () async {
    final root = await Directory.systemTemp.createTemp('page-copy-');
    addTearDown(() => deleteTempDir(root));
    final file = File('${root.path}/tylog.db');
    final real = await openDatabaseWithFile(file);
    addTearDown(real.close);
    await _makeCopy(real);
    await real.customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
    final before = await file.length();

    expect(await real.removePageCopy(), isTrue);

    expect(await file.length(), lessThan(before ~/ 2));
  });

  // Run by hand on a database of real size; prints numbers only.
  test('a copy of a real database', () async {
    final named = Platform.environment['ANTHORUM_DATABASE_COPY'];
    if (named == null) {
      return markTestSkipped('ANTHORUM_DATABASE_COPY names no database file');
    }
    final root = await Directory.systemTemp.createTemp('page-copy-real-');
    addTearDown(() => deleteTempDir(root));
    final file = File('${root.path}/copy.db');
    await File(named).copy(file.path);
    final wal = File('$named-wal');
    if (await wal.exists()) await wal.copy('${file.path}-wal');

    int size() {
      final log = File('${file.path}-wal');
      return file.lengthSync() + (log.existsSync() ? log.lengthSync() : 0);
    }

    Map<String, int> counts(Database raw) => {
      for (final table in [..._kept, 'nodes', 'derived_invalidations'])
        table: raw.select('SELECT COUNT(*) AS c FROM $table').first['c'] as int,
    };

    // A digest per table: what must stay equal, without showing any of it.
    // Row by row: the history of a real vault does not fit in memory twice.
    String digest(Database raw, String sql) {
      final query = raw.prepare(sql);
      late Digest result;
      final into = sha256.startChunkedConversion(
        ChunkedConversionSink.withCallback((all) => result = all.single),
      );
      final rows = query.selectCursor();
      while (rows.moveNext()) {
        into.add(utf8.encode('${rows.current.values}\n'));
      }
      into.close();
      query.close();
      return '$result';
    }

    Map<String, String> digests(Database raw) => {
      for (final table in _kept)
        table: digest(raw, 'SELECT * FROM $table ORDER BY rowid'),
      'metadata': digest(raw, _keptMetadata),
      'kept nodes': digest(raw, _keptNodes),
    };

    final sizeBefore = size();
    var raw = sqlite3.open(file.path);
    final countsBefore = counts(raw);
    final digestsBefore = digests(raw);
    raw.close();

    final real = await openDatabaseWithFile(file);
    final watch = Stopwatch()..start();
    // Stopped before VACUUM to time the two parts apart.
    var rowsDone = false;
    final found = await _hasCopy(real);
    var batches = 0;
    final total = await _nodeCount(real);
    final checks = (total + 499) ~/ 500 + 1;
    await real.removePageCopy(
      isCancelled: () => rowsDone = batches++ >= checks,
    );
    final rowsTime = watch.elapsed;
    watch.reset();
    await real.removePageCopy();
    final vacuumTime = watch.elapsed;
    await real.close();

    raw = sqlite3.open(file.path);
    final countsAfter = counts(raw);
    final digestsAfter = digests(raw);
    final integrity = raw.select('PRAGMA integrity_check');
    final foreignKeys = raw.select('PRAGMA foreign_key_check');
    raw.close();

    for (final table in countsBefore.keys) {
      // ignore: avoid_print
      print('$table: ${countsBefore[table]} -> ${countsAfter[table]}');
    }
    for (final name in digestsBefore.keys) {
      // ignore: avoid_print
      print('$name sha256 ${digestsAfter[name]}');
    }
    // ignore: avoid_print
    print(
      'had copy: $found, stopped before VACUUM: $rowsDone\n'
      'nodes kept ${countsAfter['nodes']}, '
      'removed ${countsBefore['nodes']! - countsAfter['nodes']!}\n'
      'bytes $sizeBefore -> ${size()}\n'
      'rows ${rowsTime.inMilliseconds} ms, '
      'VACUUM ${vacuumTime.inMilliseconds} ms',
    );
    expect(digestsAfter, digestsBefore);
    expect(integrity.map((row) => row.values.first), ['ok']);
    expect(foreignKeys, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 30)));
}
