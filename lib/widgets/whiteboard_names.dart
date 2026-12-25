/// What the cards of a board are called, from the vault index.
library;

import 'package:anthorum_core/anthorum_core.dart';

import 'whiteboard_pictures.dart' show pictureName;

/// The pages and tasks of one index by id, read once.
class BoardNames {
  BoardNames._(VaultIndex index)
    : _notes = {for (final n in index.notes.toList().reversed) n.id: n},
      _tasks = {for (final t in index.tasks.reversed) t.id: t};

  static final _kept = Expando<BoardNames>();

  /// The names of [index]; null has none.
  static BoardNames? of(VaultIndex? index) =>
      index == null ? null : _kept[index] ??= BoardNames._(index);

  final Map<String, NoteRef> _notes;
  final Map<String, TaskRef> _tasks;

  NoteRef? note(String? ref) => _notes[ref];
  TaskRef? task(String? ref) => _tasks[ref];
}

/// What [card] is called. Never its id (a number), the id of its task or the
/// path a picture is stored under: a picture has its file name, and a card
/// with no words is [unnamed].
String boardCardTitle(
  BoardCard? card,
  VaultIndex? index, {
  String unnamed = 'Untitled',
}) {
  if (card == null) return unnamed;
  final names = BoardNames.of(index);
  final title =
      switch (card.type) {
        'task' => names?.task(card.ref)?.text ?? card.text,
        'asset' => card.text ?? pictureName(card),
        _ => names?.note(card.ref)?.title ?? card.text ?? card.ref,
      } ??
      '';
  return title.trim().isEmpty ? unnamed : title;
}

/// What the page or task [ref] of a card is called, for a print.
String boardRefTitle(String ref, VaultIndex? index) {
  final names = BoardNames.of(index);
  return names?.note(ref)?.title ?? names?.task(ref)?.text ?? ref;
}
