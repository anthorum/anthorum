import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/database/note_persistence.dart';
import 'package:anthorum/database/anthorum_database.dart';

void main() {
  late AnthorumDatabase database;

  setUp(() => database = AnthorumDatabase(NativeDatabase.memory()));
  tearDown(() => database.close());

  test(
    'incrementally indexes Unicode node text and excludes tombstones',
    () async {
      await persistNoteSource(
        database: database,
        path: 'notes/pt.typ',
        source:
            '#show: tylog.note.with(id: "pt", title: "Ação")\nárvore rápida',
        updatedAtMs: 1,
      );
      await persistNoteSource(
        database: database,
        path: 'notes/deleted.typ',
        source: '#show: tylog.note.with(id: "deleted", title: "Gone")\nsecret',
        updatedAtMs: 1,
      );
      await persistNoteSource(
        database: database,
        deleted: true,
        path: 'notes/deleted.typ',
        source: '#show: tylog.note.with(id: "deleted", title: "Gone")\nsecret',
        updatedAtMs: 2,
      );

      expect(await database.searchNodeIds('acao'), ['pt']);
      expect(await database.searchNodeIds('arvore'), ['pt']);
      expect(await database.searchNodeIds('secret'), isEmpty);
      expect(database.searchNodeIds('acao', limit: 101), throwsArgumentError);
    },
  );

  test('finds Cyrillic entity titles and ref-note labels', () async {
    await persistNoteSource(
      database: database,
      path: 'notes/run.typ',
      source: '#show: tylog.note.with(id: "run", title: "Пробежка")\n',
      updatedAtMs: 1,
    );
    await persistNoteSource(
      database: database,
      path: 'daily/2023/04/2023-04-01.typ',
      source:
          '#show: tylog.note.with(id: "2023-04-01", title: "2023-04-01", kind: "daily")\n'
          '- #tylog.ref-note("Пробежка")[Пробежка]\n',
      updatedAtMs: 1,
    );

    expect(await database.searchNodeIds('пробежка'), ['run', '2023-04-01']);
  });

  test('resolves imported durable node IDs to note paths', () async {
    await persistNoteSource(
      database: database,
      path: 'daily/2023/04/2023-04-01.typ',
      source:
          '#show: tylog.note.with(id: "2023-04-01", title: "2023-04-01", kind: "daily")\n'
          '- #tylog.ref-note("Пробежка")[Пробежка]\n',
    );
    await database.customStatement('UPDATE nodes SET id = ? WHERE id = ?', [
      'imported-daily-id',
      '2023-04-01',
    ]);
    await database.customStatement(
      'UPDATE node_search_fts SET node_id = ? WHERE node_id = ?',
      ['imported-daily-id', '2023-04-01'],
    );

    expect(await database.nodePathsForIds(['imported-daily-id']), {
      'imported-daily-id': 'daily/2023/04/2023-04-01.typ',
    });
  });
}
