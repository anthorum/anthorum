// The passages of a note and their fingerprints (SL.9): what is built on a
// note remembers the fingerprint of the passage it rests on, never its words,
// so a deleted text leaves no copy behind.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'maintenance.dart' show loadVaultIndex;
import 'models.dart' show NoteRef;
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

/// Where the notes with [ids] are now, with their text. An id without an
/// entry has no note here. The saved index only says where to look first: an
/// entry is what the file says at this moment.
Future<Map<String, List<({String path, String source})>>> readNotesById(
  VaultStorage storage,
  Set<String> ids,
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
  final index = await loadVaultIndex(storage);
  for (final note in index?.notes ?? const <NoteRef>[]) {
    if (ids.contains(note.id) && tried.add(note.path)) await read(note.path);
  }
  if (ids.every(out.containsKey)) return out;
  for (final entry in await storage.list(recursive: true)) {
    if (entry.isDirectory ||
        !entry.path.endsWith('.typ') ||
        entry.path.startsWith('_') ||
        !tried.add(entry.path)) {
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
