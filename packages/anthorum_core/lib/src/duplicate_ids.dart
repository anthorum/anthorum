// Notes that arrive with an id another note already holds (graph format
// GF.3c): a claim names a note by id, so two notes with one id cannot be told
// apart. A Finder copy, a sync keep-both copy or an import keeps the old id.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'attention.dart';
import 'group_space.dart' show groupCopies;
import 'models.dart';
import 'scanner.dart' show replaceNoteFields, replaceNoteProperty;
import 'storage.dart';
import 'values.dart' show typstString;
import 'vault.dart' show reserveNoteId;

/// The ids two or more notes share, each with its notes' paths in keep
/// order: the shortest path first (a copy's name is the original's plus
/// something), then path order. The same notes give the same order on every
/// device, so two devices fixing the same clash write the same bytes and
/// sync settles.
Map<String, List<String>> sharedNoteIds(Iterable<NoteRef> notes) {
  final byId = <String, List<String>>{};
  for (final note in notes) {
    if (note.id.isNotEmpty) (byId[note.id] ??= []).add(note.path);
  }
  byId.removeWhere((_, paths) => paths.length < 2);
  for (final paths in byId.values) {
    paths.sort(
      (a, b) => a.length != b.length ? a.length - b.length : a.compareTo(b),
    );
  }
  return Map.fromEntries(
    byId.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );
}

/// The new id of every note that gives up a shared id: the first note in
/// keep order keeps it, so links to it stay valid; each other note gets the
/// next free `<id>-N`.
Map<String, String> duplicateIdRenames(Iterable<NoteRef> notes) {
  final known = {for (final note in notes) note.id};
  return {
    for (final entry in sharedNoteIds(notes).entries)
      for (final path in entry.value.skip(1))
        path: reserveNoteId(entry.key, known),
  };
}

/// Gives each note of [index] that shares an id with an earlier note
/// ([duplicateIdRenames]) its new id, in place: only the header's `id`, plus
/// `attention: "new"` and a short `attention_reason`, so it shows in
/// Incoming. Returns the paths written. A note that is not this vault's own
/// to rewrite is left as it is and stays in the health report
/// (`duplicate-note-id`): a read-only vault, a mounted folder (`ext/`), a
/// project file, a sync conflict copy or a group keep-both copy (taking that
/// copy would carry the new id over the original), or a page that
/// [keepSharedIds] recorded. A note whose bytes
/// changed since [index] read them is left for the next scan, and the paths in
/// [keep] are left as they are.
Future<List<String>> giveDuplicateIdsNewIds(
  VaultStorage storage,
  VaultIndex index, {
  Set<String> keep = const {},
}) async {
  if (storage is ReadOnlyVaultStorage) return const [];
  final renames = duplicateIdRenames(index.notes);
  if (renames.isEmpty) return const [];
  final keepers = {
    for (final paths in sharedNoteIds(index.notes).values)
      for (final path in paths.skip(1)) path: paths.first,
  };
  final left = await _keptSharedIds(storage);
  final copies = {for (final c in await groupCopies(storage)) c.copy};
  final written = <String>[];
  for (final MapEntry(key: path, value: id) in renames.entries) {
    final note = index.notesByPath[path]!;
    if (path.startsWith('ext/') ||
        path.contains('.remote-conflict-') ||
        note.metadataSource == 'project-file' ||
        copies.contains(path) ||
        keep.contains(path) ||
        left.contains((note.id, path))) {
      continue;
    }
    // Gone or locked since the scan: the next one sees it again.
    final bytes = await _tryRead(storage, path);
    if (bytes == null) continue;
    if (note.contentHash != null &&
        sha256.convert(bytes).toString() != note.contentHash) {
      continue;
    }
    String text;
    try {
      text = replaceNoteFields(utf8.decode(bytes), {'id': typstString(id)});
      text = replaceNoteProperty(text, 'attention', 'new');
      text = replaceNoteProperty(
        text,
        'attention_reason',
        'Had the id ${note.id} of ${keepers[path]}; now $id',
      );
    } on Object {
      continue; // no managed header to edit: the health report lists it
    }
    // shortcut: a save landing between this check and the write is lost;
    // storage has no conditional write. The window is one hash long.
    final now = await _tryRead(storage, path);
    if (now == null || !_same(now, bytes)) continue;
    await storage.writeBytes(path, utf8.encode(text));
    written.add(path);
  }
  return written;
}

/// Records that [notes] keep the ids they share, on every device, until a
/// person sorts them out.
Future<void> keepSharedIds(
  VaultStorage storage,
  String device,
  Iterable<NoteRef> notes,
) async {
  final known = await _keptSharedIds(storage);
  final at = DateTime.now().toUtc().toIso8601String();
  await appendDecisions(storage, device, [
    for (final note in notes)
      if (!known.contains((note.id, note.path)))
        Decision(
          at: at,
          device: device,
          item: note.id,
          source: sharedIdDecisionSource,
          action: 'ignored',
          target: note.path,
          context: 'dedupe',
        ),
  ]);
}

Future<Set<(String, String)>> _keptSharedIds(VaultStorage storage) async => {
  for (final row in await loadDecisions(storage, includeEnrichment: false))
    if (row.source == sharedIdDecisionSource) (row.item, row.target ?? ''),
};

Future<List<int>?> _tryRead(VaultStorage storage, String path) async {
  try {
    return await storage.readBytes(path);
  } on Exception {
    return null;
  }
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
