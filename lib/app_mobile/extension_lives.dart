import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/extension.dart';

import '../extensions.dart';

/// What all extensions of this build do while the home screen is there, as
/// one. The home screen makes it, and disposes it.
class ExtensionLives extends ExtensionLife {
  /// By the id of its extension.
  late final _lives = <String, ExtensionLife>{
    for (final extension in appExtensions)
      extension.id: ?extension.start()?..addListener(_changed),
  };

  /// Another number when what they show has changed.
  int get revision => _revision;
  var _revision = 0;

  void _changed() {
    _revision++;
    notifyListeners();
  }

  /// Follows the switches of the open vault; true when one changed that does
  /// something here.
  bool follow(Set<String> enabled) {
    final before = {for (final extension in activeExtensions) extension.id};
    activeExtensions = [
      for (final extension in appExtensions)
        if (enabled.contains(extension.id)) extension,
    ];
    var changed = false;
    for (final MapEntry(key: id, value: life) in _lives.entries) {
      final on = enabled.contains(id);
      if (on == before.contains(id)) continue;
      life.switched(on);
      changed = true;
    }
    return changed;
  }

  @override
  void dayShown() {
    for (final life in _lives.values) {
      life.dayShown();
    }
  }

  @override
  void notesChanged(VaultStorage? storage) {
    for (final life in _lives.values) {
      life.notesChanged(storage);
    }
  }

  @override
  List<CalendarItem> events(String day) => [
    for (final life in _lives.values) ...life.events(day),
  ];

  @override
  String? eventText(String path, String day) => _lives.values
      .map((life) => life.eventText(path, day))
      .nonNulls
      .firstOrNull;

  @override
  List<NoteRef> incoming(String day, {bool pending = false}) => [
    for (final life in _lives.values) ...life.incoming(day, pending: pending),
  ];

  @override
  List<NoteRef> taskIncoming(Iterable<TaskRef> tasks, String day) => [
    for (final life in _lives.values) ...life.taskIncoming(tasks, day),
  ];

  @override
  Future<void> decided(NoteRef note) async {
    for (final life in _lives.values) {
      await life.decided(note);
    }
  }

  @override
  List<NoteRef> get outsideNotes => [
    for (final life in _lives.values) ...life.outsideNotes,
  ];

  @override
  void dispose() {
    for (final life in _lives.values) {
      life.dispose();
    }
    activeExtensions = const [];
    super.dispose();
  }
}
