// Surface: vaultsGroupSpace
// The page a vault opens on. The maker marks one page in its own header, so
// the mark travels with every way of sharing and older versions keep it.
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/table/list_shell.dart' show ListAction;
import 'package:material_ui/material_ui.dart' show Icons;

/// The page [path] says that its vault opens on it.
bool isFirstPage(NoteRef note) =>
    '${note.properties[firstPageField]}' == 'true';

/// Whether [note] is a page of one of the [packs] installed into the vault.
bool ofPack(NoteRef note, Iterable<String> packs) =>
    packs.any((id) => note.path.startsWith('projects/$id/'));

/// The marked page; with two marks the first by path, the same on every device.
/// Pages of the [packs] installed into a vault don't choose for it.
String? markedFirstPage(
  Iterable<NoteRef> notes, {
  Iterable<String> packs = const [],
}) {
  final marked = [
    for (final note in notes)
      if (isFirstPage(note) && !ofPack(note, packs)) note.path,
  ]..sort();
  return marked.firstOrNull;
}

/// The page a shared vault opens on: the marked one, or the one its maker's app
/// named ([shareOpen]). Null: the Library, whose list says what is in it. A
/// trip's own page is not taken by itself: it can be empty.
String? sharedFirstPage(
  VaultIndex index, {
  String? shareOpen,
  Iterable<String> packs = const [],
}) =>
    markedFirstPage(index.notes, packs: packs) ??
    (index.notesByPath.containsKey(shareOpen) ? shareOpen : null);

/// Marks [page] in the vault, or takes its mark off. Only one page has it.
/// False when a write was refused.
Future<bool> markFirstPage(
  VaultIndex index,
  NoteRef page,
  Future<bool> Function(NoteRef note, String Function(String source)) write,
) async {
  final on = !isFirstPage(page);
  final removed = <NoteRef>[];
  for (final note in index.notes) {
    if (note.path == page.path || !isFirstPage(note)) continue;
    // Also one that was not saved: the open page has the change already.
    removed.add(note);
    if (!await write(note, _unmarked)) {
      for (final old in removed) {
        await write(old, _marked);
      }
      return false;
    }
  }
  final saved = await write(page, on ? _marked : _unmarked);
  if (!saved) {
    // The open page keeps an unsaved change and saves it later: it goes back.
    await write(page, on ? _unmarked : _marked);
    for (final old in removed) {
      await write(old, _marked);
    }
  }
  return saved;
}

String _marked(String source) =>
    replaceNoteProperty(source, firstPageField, true);

String _unmarked(String source) => removeNoteProperty(source, firstPageField);

/// The page menu's line for [page].
ListAction firstPageAction(NoteRef page, void Function() onTap) => ListAction(
  isFirstPage(page) ? 'Stop opening this box here' : 'Open this box here',
  Icons.flag_outlined,
  onTap,
);

/// Whether several people edit the vault in [storage].
Future<bool> isGroupVault(VaultStorage storage) =>
    storage.exists(groupSpacePath);
