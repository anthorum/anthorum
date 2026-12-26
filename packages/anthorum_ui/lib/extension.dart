import 'package:anthorum_core/anthorum_core.dart' show NoteRef, VaultStorage;
import 'package:flutter/widgets.dart';

import 'surfaces.dart';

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
}

/// A way into an extension. Its name and its place are those of [surface].
class ExtensionEntry {
  const ExtensionEntry(this.surface, this.icon, this.open);

  final Surface surface;
  final IconData icon;
  final Future<void> Function(ExtensionHost host) open;
}

/// What the app gives an extension that a person opens. A vault is open then.
abstract interface class ExtensionHost {
  /// The home screen's own.
  BuildContext get context;

  VaultStorage get storage;

  /// Every page of the vault, as the index knows it now.
  Iterable<NoteRef> get notes;

  /// Names this device in files that each device writes for itself.
  String get deviceId;

  /// How the lists of the app are shown on this device, by list.
  Map<String, String> get listPrefs;

  /// Keeps [prefs]; those of other lists stay.
  void keepListPrefs(Map<String, String> prefs);

  /// Paths of the pages whose text has the words of [query].
  Future<Set<String>> searchPaths(String query);

  Future<void> openPath(String path);

  /// Opens the table of a [kind] of page, in the view [viewId] if it has it.
  Future<void> openKindTable(String kind, {String? viewId});
}
