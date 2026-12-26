// What screens work out from the whole index, kept until the index changes.

import 'package:anthorum_core/models.dart';
import 'package:flutter/foundation.dart';

class _Views extends ChangeNotifier {
  int revision = 0;
  final kept = <Object, (Object? on, Object? value)>{};

  void changed() {
    revision += 1;
    kept.clear();
    notifyListeners();
  }
}

final _views = Expando<_Views>();

/// One cache of derived views per index. The workspace changes its index in
/// place, so the object alone says nothing: whoever changes it calls
/// [viewsChanged] once the change is made.
extension IndexViews on VaultIndex {
  _Views get _own => _views[this] ??= _Views();

  /// Another number after each change of this index.
  int get viewsRevision => _own.revision;

  /// Tells after each change of this index. A screen on a route of its own
  /// listens: the home screen does not build it again.
  Listenable get viewsChanges => _own;

  void viewsChanged() => _own.changed();

  /// The view [name], made at most once until the index or [on] changes. [on]
  /// holds everything else that [make] reads, as a record: lists in it count
  /// as changed when they are other lists.
  T view<T>(String name, T Function() make, {Object? on}) {
    if (_own.kept[name] case (final before, final T value) when before == on) {
      return value;
    }
    final value = make();
    _own.kept[name] = (on, value);
    return value;
  }

  /// [VaultIndex.notes] without its copy and sort on each call. Don't change
  /// the list.
  List<NoteRef> get notesView => view('notes', () => notes);

  /// The notes of one kind, in the order of [notesView].
  List<NoteRef> notesOfKindView(String kind) => view(
    'kind $kind',
    () => [
      for (final note in notesView)
        if (note.kind == kind) note,
    ],
  );
}
