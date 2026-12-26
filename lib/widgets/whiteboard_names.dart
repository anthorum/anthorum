/// What the cards of a board are called, from the vault index.
library;

import 'package:anthorum_core/anthorum_core.dart';

import '../index_views.dart';
import 'whiteboard_pictures.dart' show pictureName;

/// The pages and tasks of one index by id, read once after each change of it.
class BoardNames {
  BoardNames._(VaultIndex index)
    : _notes = {for (final n in index.notes.toList().reversed) n.id: n},
      _tasks = {for (final t in index.tasks.reversed) t.id: t};

  /// The names of [index]; null has none.
  static BoardNames? of(VaultIndex? index) =>
      index?.view('titles by id', () => BoardNames._(index));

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

/// The first words of a page for its card, without Typst markup. [title] is
/// on the card already.
String boardNotePreview(String source, {String? title}) {
  final text = source.trimLeft();
  final header = RegExp(
    r'^#show: (?:tylog|anthorum)\.note',
    multiLine: true,
  ).firstMatch(text);
  var body = 0;
  if (header != null) {
    // Skip the whole header call, which usually spans several lines; quoted
    // values may contain parentheses.
    var depth = 0;
    var quoted = false;
    for (
      var i = text.indexOf('(', header.start);
      i >= 0 && i < text.length;
      i++
    ) {
      final c = text[i];
      if (quoted) {
        if (c == '\\') {
          i++;
        } else if (c == '"') {
          quoted = false;
        }
      } else if (c == '"') {
        quoted = true;
      } else if (c == '(') {
        depth++;
      } else if (c == ')' && --depth == 0) {
        body = i + 1;
        break;
      }
    }
  }
  return text
      .substring(body)
      .split('\n')
      .skipWhile((line) => line.trim().isEmpty || line.startsWith('#import '))
      // A card shows its title already: drop heading markers and a first heading that repeats it.
      .map((line) => line.replaceFirst(RegExp(r'^=+\s+'), ''))
      .skipWhile((line) => line.trim().isEmpty || line.trim() == title)
      .map(_plainLine)
      .join('\n')
      .trimLeft();
}

/// A preview line without Typst markup: `#tylog.ref-note("id")[Card]` shows
/// as `Card`, other calls without content go, and list markers are dropped.
String _plainLine(String line) {
  const call = r'#[A-Za-z_][\w.-]*\((?:"(?:[^"\\]|\\.)*"|[^()"])*\)';
  return line
      .replaceAllMapped(RegExp('$call\\[([^\\]]*)\\]'), (m) => m[1]!)
      .replaceAll(RegExp(call), '')
      .replaceFirst(RegExp(r'^\s*[-+]\s+'), '')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trimRight();
}
