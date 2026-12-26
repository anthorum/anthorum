import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/widgets.dart';

import 'extension_boards.dart';
import 'surfaces.dart';

export 'extension_boards.dart';

/// An extension that is a package of its own. The app knows it through this
/// class alone, by its line in the app's `lib/extensions.dart`: a build
/// without that line has no trace of it.
abstract class AppExtension {
  const AppExtension();

  /// Its id in `optionalBuiltInExtensions`. The app asks an extension for
  /// something only while the open vault has it on.
  String get id;

  /// Its rows in More.
  List<ExtensionEntry> get more => const [];

  /// Kinds of page that something outside the app writes (a news bot): their
  /// table offers no New.
  Set<String> get keptKinds => const {};

  /// Controls above the fields of [note] in its peek; null shows none.
  Widget? recordActions(VaultStorage storage, NoteRef note) => null;

  /// Its own settings, on its page in Settings.
  Widget? get settings => null;

  /// Whether this device already uses it (a sign-in, for example). A vault
  /// that has not chosen yet switches it on then.
  Future<bool> get inUse async => false;

  /// What it does while the home screen is there, also with a vault that has
  /// it off. The home screen makes one and disposes it; null when it does
  /// nothing by itself.
  ExtensionLife? start() => null;

  /// Its rows in the menu of the page [note].
  List<ExtensionLine> pageActions(VaultIndex index, NoteRef note) => const [];

  /// Its rows above the references of a day page.
  List<ExtensionLine> dayLines(VaultIndex index) => const [];

  /// What it says about [task] in the task's row of chips, drawn with [chip];
  /// null says nothing.
  Widget? taskChip(
    TaskRef task,
    Widget Function(String id, String label, String tooltip) chip,
  ) => null;

  /// Kinds of calendar that a person can add in Settings, by name: each asks
  /// for what it needs and answers the calendars to add, null for none.
  Map<String, Future<List<Map<String, dynamic>>?> Function(BuildContext)>
  get calendars => const {};

  /// Pages that a whiteboard can add at once, as a tree; null for none.
  ExtensionTree? get boardTree => null;

  /// The kind of whiteboard that it draws; null for none. Asked also while
  /// the open vault has it off: a saved board looks the same then.
  BoardKind? get boardKind => null;
}

/// The extensions that the open vault has on, for widgets far below the home
/// screen, which keeps it in step with the vault.
List<AppExtension> activeExtensions = const [];

/// A way into an extension. Its name and its place are those of [surface].
class ExtensionEntry {
  const ExtensionEntry(this.surface, this.icon, this.open);

  final Surface surface;
  final IconData icon;
  final Future<void> Function(ExtensionHost host) open;
}

/// A row that an extension adds to a page of the app, named by [surface].
class ExtensionLine {
  const ExtensionLine(this.surface, this.key, this.open, {this.count});

  final Surface surface;
  final String key;
  final Future<void> Function(ExtensionHost host) open;

  /// Shown at the end of the row.
  final int? count;
}

/// The pages that [has] picks, for "Add from ..." on a whiteboard.
class ExtensionTree {
  const ExtensionTree({
    required this.label,
    required this.none,
    required this.has,
  });

  /// In the Add menu.
  final String label;

  /// Said when the vault has no such page.
  final String none;
  final bool Function(NoteRef note) has;
}

/// What an extension does and holds while the home screen is there. It tells
/// its listeners when what it shows has changed. While it is off, it shows
/// nothing and asks no server.
abstract class ExtensionLife extends ChangeNotifier {
  /// The open vault has it on or off now. Called only when that changed.
  void switched(bool on) {}

  /// The page of a day came on screen, in the app a person runs.
  void dayShown() {}

  /// The vault's pages changed, or another vault is open; null when none is.
  void notesChanged(VaultStorage? storage) {}

  /// Its events on [day], as yyyy-mm-dd.
  List<CalendarItem> events(String day) => const [];

  /// What to say when a person taps the event at [path], one of its own.
  String? eventText(String path, String day) => null;

  /// Its items for Incoming on [day]. [pending]: also the ones of later days
  /// that wait for an answer.
  List<NoteRef> incoming(String day, {bool pending = false}) => const [];

  /// Its items for today's Incoming about the vault's own [tasks].
  List<NoteRef> taskIncoming(Iterable<TaskRef> tasks, String day) => const [];

  /// The person answered an item of Incoming. Not every one is its own.
  Future<void> decided(NoteRef note) async {}

  /// Pages outside the vault that a field can link to.
  List<NoteRef> get outsideNotes => const [];
}

/// What the app gives an extension that a person opens. A vault is open then.
abstract interface class ExtensionHost {
  /// The home screen's own.
  BuildContext get context;

  VaultStorage get storage;

  /// The same files, for what a sync must take along: it marks each write.
  VaultStorage get markedStorage;

  /// Every page of the vault, as the index knows it now.
  Iterable<NoteRef> get notes;

  /// False while the index is not there yet, so [notes] is empty.
  bool get notesReady;

  /// Names this device in files that each device writes for itself.
  String get deviceId;

  /// How the lists of the app are shown on this device, by list.
  Map<String, String> get listPrefs;

  /// Keeps [prefs]; those of other lists stay.
  void keepListPrefs(Map<String, String> prefs);

  /// Paths of the pages whose text has the words of [query].
  Future<Set<String>> searchPaths(String query);

  Future<void> openPath(String path);

  /// Opens a saved whiteboard.
  void openBoard(Board board);

  /// Opens the table of a [kind] of page, in the view [viewId] if it has it.
  Future<void> openKindTable(String kind, {String? viewId});
}
