// Feature: books
// How far a book is read: worked out from the place kept for each chapter, so
// nothing is written into the book's pages.

import 'package:anthorum_core/book_import.dart' show chapterKind;
import 'package:anthorum_core/models.dart';

import 'things.dart';
import 'vault_registry.dart' show RecentNote;

class BookProgress {
  /// [recent] has the last opened first. A book that was read to its end has
  /// no [next], unless it is being read again.
  factory BookProgress(List<NoteRef> chapters, Iterable<RecentNote> recent) {
    final at = {for (final (i, note) in chapters.indexed) note.path: i};
    final places = List<double>.filled(chapters.length, 0);
    final finished = <int>{};
    int? last;
    for (final read in recent) {
      final i = at[read.path];
      if (i == null) continue;
      last ??= i;
      places[i] = read.progress;
      if (read.finished) finished.add(i);
    }
    int? next;
    if (last != null && !finished.contains(last)) {
      next = last;
    } else {
      // The first one still to read after it, else one that was skipped.
      for (var step = 0; step < chapters.length && next == null; step++) {
        final i = ((last ?? 0) + step) % chapters.length;
        if (!finished.contains(i)) next = i;
      }
    }
    // Read again: where it was left. Not in the last chapter, where the person
    // may only have scrolled back after the end.
    if (next == null &&
        last != null &&
        last < chapters.length - 1 &&
        places[last] > 0 &&
        places[last] < RecentNote.doneAt) {
      next = last;
    }
    return BookProgress._(chapters, places, finished, next, last != null);
  }

  const BookProgress._(
    this.chapters,
    this._places,
    this._finished,
    this._next,
    this.started,
  );

  /// The chapters of [book] in reading order; empty when it is not a book.
  /// Their file names start with their number, with zeros in front.
  static List<NoteRef> chaptersOf(Things things, NoteRef book) =>
      !things.isBook(book)
      ? const []
      : ([
          for (final child in things.children[book.id] ?? const <NoteRef>[])
            if (child.kind == chapterKind) child,
        ]..sort((a, b) => a.path.compareTo(b.path)));

  final List<NoteRef> chapters;
  final List<double> _places;
  final Set<int> _finished;
  final int? _next;

  /// Whether a chapter was ever opened.
  final bool started;

  bool isFinished(int chapter) => _finished.contains(chapter);

  /// How far chapter [chapter] was read the last time, 0 to 1.
  double placeIn(int chapter) => _places[chapter];

  bool get done => _next == null;

  /// The chapter Continue opens.
  NoteRef? get next => _next == null ? null : chapters[_next];

  /// The part of the book that is read, each chapter counting the same.
  double get fraction {
    if (chapters.isEmpty) return 0;
    var sum = 0.0;
    for (var i = 0; i < chapters.length; i++) {
      sum += isFinished(i) ? 1 : _places[i];
    }
    return sum / chapters.length;
  }

  /// "Chapter 7 of 40".
  String get line {
    final count = chapters.length;
    final all = '$count chapter${count == 1 ? '' : 's'}';
    if (done) return 'Finished · $all';
    return started ? 'Chapter ${_next! + 1} of $count' : all;
  }
}
