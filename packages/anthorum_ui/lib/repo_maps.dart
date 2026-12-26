import 'package:anthorum_core/anthorum_core.dart'
    show GitHubRepoRef, NoteRef, RepoFileMention, VaultIndex, VaultStorage;
import 'package:flutter/widgets.dart';

import 'extension.dart';
import 'github_client.dart';

/// The repo map, a package that is one part of the Developer extension: the
/// rest of it stays in the app, so it is no `AppExtension` and has no switch
/// of its own. The app knows it by its line in `lib/extensions.dart`.
abstract class RepoMapPart {
  const RepoMapPart();

  /// Its name for `tool/leave_out.py`.
  String get id;

  /// Made once by the home screen, for as long as that is there.
  RepoMaps start(RepoMapHost host);
}

/// The repo maps of the open vault.
abstract interface class RepoMaps {
  /// What stands above the open [note] with the text [text]: the repository
  /// it is about, and the files it names.
  List<Widget> strips(NoteRef note, String text);

  /// Opens the map of [repo], with the files [named] by [namedBy] first.
  Future<void> openRepoMap(
    GitHubRepoRef repo, {
    List<RepoFileMention> named,
    NoteRef? namedBy,
  });

  /// How a board opens a task's file; null while the maps are off.
  void Function(GitHubRepoRef, List<RepoFileMention>, NoteRef)?
  get openTaskFiles;

  /// The home screen is gone.
  void dispose();
}

/// What the app gives the repo maps. No vault has to be open.
abstract interface class RepoMapHost implements ExtensionHost {
  bool get mounted;

  /// The app a person runs, not a test of it.
  bool get onDevice;

  /// Developer is on in the open vault.
  bool get repoMapsOn;

  /// The files of the open vault, or null.
  VaultStorage? get openStorage;

  /// Its id in the list of vaults, or null.
  String? get openVaultId;

  VaultIndex? get openIndex;

  /// A sync or a new index is running, so nothing writes in the background.
  bool get vaultBusy;

  Future<GitHubClient> githubClient();

  /// Replaces all of [listPrefs] and saves them.
  Future<void> replaceListPrefs(Map<String, String> prefs);

  /// A map was written to [path] in [storage]: sync takes it along.
  void mapWritten(VaultStorage storage, String path);

  void openUrl(String url);

  /// Runs [fn] and draws the home screen again.
  void rebuild(VoidCallback fn);
}
