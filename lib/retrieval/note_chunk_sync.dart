import 'dart:convert';
import 'dart:math' show min;

import 'package:anthorum_core/helper_name.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';

import '../database/anthorum_database.dart';
import 'chunking.dart';

const _notesPerTransaction = 100;

Iterable<List<T>> _parts<T>(List<T> all) sync* {
  for (var at = 0; at < all.length; at += _notesPerTransaction) {
    yield all.sublist(at, min(at + _notesPerTransaction, all.length));
  }
}

class NoteChunkSyncResult {
  const NoteChunkSyncResult({
    required this.added,
    required this.unchanged,
    required this.removed,
    required this.chunks,
  });

  final int added;
  final int unchanged;
  final int removed;
  final int chunks;
}

/// A page to cut into passages. [stamp] says which content of the page this is
/// (its hash in the vault index); it is kept, so a later start knows without
/// reading the page that nothing changed.
typedef PageText = ({String title, String text, String? stamp});

/// Upserts [notes] (changed or new notes; unchanged ones are no-ops) and
/// removes note sources whose path is not in [allPaths] (default: the keys of
/// [notes], i.e. a full sync).
Future<NoteChunkSyncResult> syncNoteChunks(
  AnthorumDatabase db,
  Map<String, ({String title, String text})> notes, {
  Set<String>? allPaths,
}) => _syncTextChunks(
  db,
  notes.keys,
  _inMemory(notes),
  kind: 'note',
  keep: allPaths ?? notes.keys.toSet(),
);

/// Makes the passages match the pages of the vault: [stamps] holds every page
/// with the hash of its content, and only a page with another hash than last
/// time is asked from [read]. A page [read] leaves out keeps its passages and
/// is asked for again next time.
Future<NoteChunkSyncResult> syncPageChunks(
  AnthorumDatabase db,
  Map<String, String> stamps,
  Future<Map<String, PageText>> Function(List<String> paths) read,
) => _syncTextChunks(
  db,
  stamps.keys,
  read,
  kind: 'note',
  keep: stamps.keys.toSet(),
  stamps: stamps,
);

/// A full sync of bundled docs; cleanup is scoped to doc sources.
Future<NoteChunkSyncResult> syncDocChunks(
  AnthorumDatabase db,
  Map<String, ({String title, String text})> docs,
) => _syncTextChunks(
  db,
  docs.keys,
  _inMemory(docs),
  kind: 'doc',
  keep: docs.keys.toSet(),
);

/// The pages that have passages to search.
Future<List<String>> searchedPages(AnthorumDatabase db) async => [
  for (final source in await (db.select(
    db.sources,
  )..where((row) => row.kind.equals('note'))).get())
    ?source.locator,
];

/// Drops the passages of everything search does not show. Older versions made
/// them for each PDF that was opened, and prepared them for nothing.
Future<int> removeUnsearchedChunks(AnthorumDatabase db) => db.customUpdate(
  'DELETE FROM chunks WHERE source_version_id IN '
  '(SELECT v.id FROM source_versions v JOIN sources s ON s.id = v.source_id '
  "WHERE s.kind NOT IN ('note', 'doc'))",
  updates: {db.chunks},
  updateKind: UpdateKind.delete,
);

Future<Map<String, PageText>> Function(List<String>) _inMemory(
  Map<String, ({String title, String text})> pages,
) =>
    (paths) async => {
      for (final path in paths)
        path: (title: pages[path]!.title, text: pages[path]!.text, stamp: null),
    };

String _attributes(String? stamp) => jsonEncode({'stamp': ?stamp});

Future<NoteChunkSyncResult> _syncTextChunks(
  AnthorumDatabase db,
  Iterable<String> paths,
  Future<Map<String, PageText>> Function(List<String> paths) read, {
  required String kind,
  required Set<String> keep,
  Map<String, String>? stamps,
}) async {
  var added = 0;
  var unchanged = 0;
  var removed = 0;
  var chunks = 0;
  final now = DateTime.now().millisecondsSinceEpoch;
  // Asked once for all: one question per note made an index of a large vault
  // tens of thousands of them.
  final sources = {
    for (final row in await (db.select(
      db.sources,
    )..where((row) => row.kind.equals(kind))).get())
      row.id: row,
  };
  final versions =
      (await (db.selectOnly(db.sourceVersions).join([
                  innerJoin(
                    db.sources,
                    db.sources.id.equalsExp(db.sourceVersions.sourceId),
                    useColumns: false,
                  ),
                ])
                ..addColumns([db.sourceVersions.id])
                ..where(db.sources.kind.equals(kind)))
              .map((row) => row.read(db.sourceVersions.id)!)
              .get())
          .toSet();

  Future<void> write(String path, PageText note) async {
    final sourceId = '$kind:$path';
    final digest = sha256
        .convert(utf8.encode(withOldHelperName(note.text)))
        .toString();
    final versionId = '$sourceId:$digest';
    final source = sources[sourceId];
    final attributes = _attributes(note.stamp);
    if (source == null) {
      await db
          .into(db.sources)
          .insert(
            SourcesCompanion.insert(
              id: sourceId,
              kind: kind,
              title: Value(note.title),
              locator: Value(path),
              attributesJson: Value(attributes),
              createdAtMs: now,
              updatedAtMs: now,
            ),
          );
    } else if (source.title != note.title ||
        source.locator != path ||
        source.attributesJson != attributes) {
      // Unchanged notes must not write: an idle resync is a no-op.
      await (db.update(
        db.sources,
      )..where((row) => row.id.equals(sourceId))).write(
        SourcesCompanion(
          title: Value(note.title),
          locator: Value(path),
          attributesJson: Value(attributes),
          updatedAtMs: Value(now),
        ),
      );
    }
    if (versions.contains(versionId)) {
      unchanged++;
      return;
    }
    await db
        .into(db.sourceVersions)
        .insert(
          SourceVersionsCompanion.insert(
            id: versionId,
            sourceId: sourceId,
            sha256: digest,
            status: 'extracted',
            pagesJson: '[]',
            createdAtMs: now,
          ),
        );
    final noteChunks = chunkText(sourceVersionId: versionId, text: note.text);
    await db.batch(
      (batch) => batch.insertAll(
        db.chunks,
        noteChunks
            .map(
              (chunk) => ChunksCompanion.insert(
                id: chunk.id,
                sourceVersionId: chunk.sourceVersionId,
                startOffset: chunk.start,
                endOffset: chunk.end,
                content: chunk.text,
                sha256: chunk.sha256,
              ),
            )
            .toList(),
      ),
    );
    await _deleteVersions(
      db,
      (row) => row.sourceId.equals(sourceId) & row.id.isNotIn([versionId]),
    );
    added++;
    chunks += noteChunks.length;
  }

  // A few notes at a time: other writers of the database wait for the end of a
  // transaction, and a stop in between keeps the notes already done.
  // The text is read before the transaction, for the same reason, and never
  // the whole vault at once.
  final written = <String, String>{};
  final wanted = [
    for (final path in paths)
      if (sources['$kind:$path'] case final source
          when stamps == null ||
              source?.locator != path ||
              source?.attributesJson != _attributes(stamps[path]))
        path,
  ];
  for (final part in _parts(wanted)) {
    final pages = await read(part);
    await db.transaction(() async {
      for (final MapEntry(key: path, value: page) in pages.entries) {
        await write(path, page);
        // A note just written has its right path again.
        written['$kind:$path'] = path;
      }
    });
  }
  final gone = [
    for (final source in sources.values)
      if (!keep.contains(written[source.id] ?? source.locator)) source.id,
  ];
  for (final part in _parts(gone)) {
    await db.transaction(() async {
      await _deleteVersions(db, (row) => row.sourceId.isIn(part));
      await (db.delete(db.sources)..where((row) => row.id.isIn(part))).go();
    });
    removed += part.length;
  }
  return NoteChunkSyncResult(
    added: added,
    unchanged: unchanged,
    removed: removed,
    chunks: chunks,
  );
}

/// Deletes matching source versions and their chunks explicitly, so stale text
/// cannot be retrieved even on a connection without foreign-key enforcement.
Future<void> _deleteVersions(
  AnthorumDatabase db,
  Expression<bool> Function($SourceVersionsTable row) filter,
) async {
  final ids =
      await (db.selectOnly(db.sourceVersions)
            ..addColumns([db.sourceVersions.id])
            ..where(filter(db.sourceVersions)))
          .map((row) => row.read(db.sourceVersions.id)!)
          .get();
  if (ids.isEmpty) return;
  await (db.delete(
    db.chunks,
  )..where((row) => row.sourceVersionId.isIn(ids))).go();
  await (db.delete(db.sourceVersions)..where((row) => row.id.isIn(ids))).go();
}
