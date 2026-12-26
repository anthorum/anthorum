// The passages of a note and their fingerprints (SL.9): what is built on a
// note remembers the fingerprint of the passage it rests on, never its words,
// so a deleted text leaves no copy behind.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'attention.dart' show loadDecisions, redirectDecisionSource;
import 'maintenance.dart' show loadVaultIndex;
import 'models.dart' show NoteRef, VaultIndex, kVaultIndexVersion;
import 'scanner.dart';
import 'storage.dart';

final _item = RegExp(r'^\s*(?:[-+/]\s|\d+\.\s|=+\s)');

/// The passages of a note, spaces and line breaks made equal: paragraphs, and
/// each heading and list item on its own. The note's header and the
/// generated block at the end are not text the person wrote.
List<String> notePassages(String source) {
  var text = source.substring(noteHeaderEnd(source) ?? 0);
  final generated = text.indexOf('// tylog:auto-entities');
  if (generated >= 0) text = text.substring(0, generated);
  final out = <String>[];
  final lines = <String>[];
  void flush() {
    final passage = normalPassage(lines.join(' '));
    if (passage.isNotEmpty) out.add(passage);
    lines.clear();
  }

  for (final line in const LineSplitter().convert(text)) {
    if (line.trim().isEmpty || _item.hasMatch(line)) flush();
    // The import line of a note without a header call.
    if (line.startsWith('#import ') || line.startsWith('#include ')) continue;
    lines.add(line);
    if (line.startsWith('=')) flush();
  }
  flush();
  return out;
}

/// [text] with one space between words.
String normalPassage(String text) =>
    text.trim().replaceAll(RegExp(r'\s+'), ' ');

/// Fingerprint of a passage: 16 hex digits, the shape of a file's in
/// `cite_shas`.
String passageSha(String passage) => sha256
    .convert(utf8.encode(normalPassage(passage)))
    .toString()
    .substring(0, 16);

Set<String> passageShas(String source) => {
  for (final passage in notePassages(source)) passageSha(passage),
};

/// The one passage of [source] that holds [words], or null when none or
/// several different ones do.
String? passageWith(String source, String words) {
  final wanted = normalPassage(words);
  if (wanted.isEmpty) return null;
  final found = {
    for (final passage in notePassages(source))
      if (passage.contains(wanted)) passage,
  };
  return found.length == 1 ? found.single : null;
}

/// Where the notes with [ids] are now, with their text; a note that was
/// renamed or merged is found under its new id. An id without an entry has
/// no note here. The saved index only says where to look first: an
/// entry is what the file says at this moment.
///
/// [scanned] is the index of a scan that has just ended: a note it lacks isn't
/// here, so the vault isn't searched for it. Without it the vault is listed,
/// and only files that changed since the saved index are read.
Future<Map<String, List<({String path, String source})>>> readNotesById(
  VaultStorage storage,
  Set<String> ids, {
  VaultIndex? scanned,
}) async {
  final out = await _readNotes(storage, ids, scanned);
  final missing = ids.where((id) => !out.containsKey(id)).toSet();
  if (missing.isEmpty) return out;
  final movedTo = {
    for (final row in await loadDecisions(storage, includeEnrichment: false))
      if (row.source == redirectDecisionSource && (row.target ?? '').isNotEmpty)
        row.item: row.target!,
  };
  final targets = <String, String>{};
  for (final id in missing) {
    var target = movedTo[id];
    // A page can move more than once; never go round in a circle.
    for (var i = 0; i < 10 && movedTo[target] != null; i++) {
      target = movedTo[target];
    }
    if (target != null) targets[id] = target;
  }
  final moved = await _readNotes(storage, targets.values.toSet(), scanned);
  for (final MapEntry(key: id, value: target) in targets.entries) {
    if (moved[target] case final notes?) out[id] = notes;
  }
  return out;
}

Future<Map<String, List<({String path, String source})>>> _readNotes(
  VaultStorage storage,
  Set<String> ids,
  VaultIndex? scanned,
) async {
  final out = <String, List<({String path, String source})>>{};
  if (ids.isEmpty) return out;
  Future<void> read(String path) async {
    final String source;
    try {
      source = await storage.readText(path);
    } catch (_) {
      return; // Gone between the listing and the read.
    }
    final id = scanNote(path, source).id;
    if (ids.contains(id)) (out[id] ??= []).add((path: path, source: source));
  }

  final tried = <String>{};
  final index = scanned ?? await loadVaultIndex(storage);
  // A list of its own: the app changes its index in place between the reads.
  final named = [
    for (final note in index?.notes ?? const <NoteRef>[])
      if (ids.contains(note.id)) note.path,
  ];
  for (final path in named) {
    if (tried.add(path)) await read(path);
  }
  if (scanned != null || ids.every(out.containsKey)) return out;
  final indexed = index?.version == kVaultIndexVersion
      ? index!.notesByPath
      : const <String, NoteRef>{};
  for (final entry in await storage.list(recursive: true)) {
    if (entry.isDirectory ||
        !entry.path.endsWith('.typ') ||
        // Not the kept earlier versions in .anthorum either.
        entry.path.startsWith(RegExp(r'[_.]')) ||
        !tried.add(entry.path)) {
      continue;
    }
    // Not written since it was indexed, so its id is the one in the index,
    // which is none of [ids]. A deleted note's id would else read every file.
    final modified = entry.modified?.millisecondsSinceEpoch;
    if (modified != null && indexed[entry.path]?.modifiedMillis == modified) {
      continue;
    }
    await read(entry.path);
  }
  return out;
}

/// The passage fingerprints of each cited note of [ids]; no entry where the
/// note isn't here.
Future<Map<String, Set<String>>> readPassageShas(
  VaultStorage storage,
  Set<String> ids,
) async => {
  for (final MapEntry(:key, :value) in (await readNotesById(
    storage,
    ids,
  )).entries)
    key: {for (final note in value) ...passageShas(note.source)},
};

/// Where the passage with [sha] stands in [source]: the fingerprints of the
/// ones before and after it, `-` at an end. It finds the passage again after
/// its words changed.
String? passagePlace(String source, String sha) {
  final shas = notePassages(source).map(passageSha).toList();
  final at = shas.indexOf(sha);
  if (at < 0) return null;
  return '${at == 0 ? '-' : shas[at - 1]} '
      '${at == shas.length - 1 ? '-' : shas[at + 1]}';
}

/// What stands now where a changed passage stood ([place], from
/// [passagePlace]), or null when it was removed or can't be found. [about] is
/// what was built on it, to choose between several.
String? passageAt(String source, String? place, {String about = ''}) {
  final passages = notePassages(source);
  final wanted = _words(about);
  int common(String passage) => _words(passage).intersection(wanted).length;
  String? closest(Iterable<String> some, int least) {
    String? best;
    for (final passage in some) {
      if (common(passage) >= least &&
          (best == null || common(passage) > common(best))) {
        best = passage;
      }
    }
    return best;
  }

  if (place?.split(' ') case [final before, final after]) {
    final shas = passages.map(passageSha).toList();
    final from = before == '-' ? -1 : shas.indexOf(before);
    final to = after == '-' ? shas.length : shas.lastIndexOf(after);
    final hasFrom = before == '-' || from >= 0;
    final hasTo = to >= 0;
    if (hasFrom && hasTo && from < to) {
      return closest(passages.sublist(from + 1, to), 0);
    }
    if (hasFrom && !hasTo && from + 1 < passages.length) {
      return passages[from + 1];
    }
    if (!hasFrom && hasTo && to > 0) return passages[to - 1];
  }
  return closest(passages, 2);
}

Set<String> _words(String text) => {
  for (final m in RegExp(r'[\p{L}\p{N}]{3,}', unicode: true).allMatches(text))
    m[0]!.toLowerCase(),
};
