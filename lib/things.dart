// The things of the Library that hold pages: a trip, a project, a book. Each
// is one row with a count, and a book keeps its chapters inside it. Worked
// out once for each change of the index, never while a screen is drawn.

import 'package:anthorum_core/book_import.dart' show chapterKind;
import 'package:anthorum_core/anthorum_core.dart' show bookKind;
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/project_vault.dart' show ownVaultOf;

const tripKind = 'trip';
const projectKind = 'project';

class Things {
  Things(Iterable<NoteRef> source) {
    final notes = source.toList();
    for (final note in notes) {
      byId[note.id] = note;
    }
    children = childrenByParent(notes);
    final own = {for (final note in notes) ?ownVaultOf(note)};
    if (own.isNotEmpty) {
      // A project in its own vault is one row here; a search finds its pages.
      for (final note in notes) {
        final parts = note.path.split('/');
        if (parts.length > 2 &&
            parts.first == 'ext' &&
            own.contains(parts[1])) {
          _inside.add(note.id);
        }
      }
    }
    for (final note in notes) {
      if (note.kind == tripKind ||
          note.kind == projectKind ||
          note.kind == bookKind ||
          (children[note.id]?.any((c) => c.kind == chapterKind) ?? false)) {
        _things[note.id] = note;
      }
    }
    for (final thing in _things.values) {
      final book = isBook(thing);
      for (final child in children[thing.id] ?? const <NoteRef>[]) {
        if (book && child.kind == chapterKind) _inside.add(child.id);
        (_in[child.id] ??= []).add(thing);
      }
    }
  }

  final byId = <String, NoteRef>{};
  late final Map<String, List<NoteRef>> children;
  final _things = <String, NoteRef>{};
  final _inside = <String>{};
  final _in = <String, List<NoteRef>>{};
  final _members = <String, Set<String>>{};

  bool isThing(NoteRef note) => _things.containsKey(note.id);

  bool isBook(NoteRef note) =>
      isThing(note) && note.kind != tripKind && note.kind != projectKind;

  /// A chapter shown inside its book, not as a row of its own.
  bool inside(NoteRef note) => _inside.contains(note.id);

  /// The trips and projects, by title: what the chip offers. Not one in its own
  /// vault: a new page would be made here, not there.
  late final List<NoteRef> groups = [
    for (final thing in _things.values)
      if (!isBook(thing) && !inside(thing) && ownVaultOf(thing) == null) thing,
  ]..sort((a, b) => a.title.compareTo(b.title));

  /// Everything below [thing], chapters of a book in a trip too.
  Set<String> members(NoteRef thing) => _members[thing.id] ??= () {
    final seen = <String>{};
    final next = [thing.id];
    while (next.isNotEmpty) {
      for (final child in children[next.removeLast()] ?? const <NoteRef>[]) {
        if (child.id != thing.id && seen.add(child.id)) next.add(child.id);
      }
    }
    return seen;
  }();

  /// "Trip", "Project" or "Book".
  String word(NoteRef thing) => switch (thing.kind) {
    tripKind => 'Trip',
    projectKind => 'Project',
    _ => 'Book',
  };

  /// "Trip · 8 pages", "Book · 40 chapters"; '' for a page that holds nothing.
  String holds(NoteRef note) {
    if (!isThing(note)) return '';
    if (ownVaultOf(note) != null) return '${word(note)} · in its own vault';
    final book = isBook(note);
    final count = members(
      note,
    ).where((id) => book || !_inside.contains(id)).length;
    if (count == 0) return word(note);
    final one = book ? 'chapter' : 'page';
    return '${word(note)} · $count $one${count == 1 ? '' : 's'}';
  }

  /// "in Trip Lisbon", or '' for a page that belongs to nothing.
  String belongs(NoteRef note) {
    final titles = [for (final thing in _in[note.id] ?? const []) thing.title];
    return titles.isEmpty ? '' : 'in ${titles.join(', ')}';
  }
}
