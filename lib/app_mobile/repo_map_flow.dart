import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart'
    show GitHubRepoRef, RepoFileMention, RepoPathIndex, tasksNamingFiles;
import 'package:anthorum_core/anthorum_core.dart' show RepoMap;
import 'package:material_ui/material_ui.dart';

import 'package:anthorum_ui/desktop.dart';
import 'package:anthorum_ui/ds/constants.dart';
import '../github/github_client.dart' show GitHubClient;
import '../models.dart';
import '../repo_map_follow.dart';
import '../repo_map_service.dart';
import 'package:anthorum_ui/surfaces.dart';
import '../vault.dart';
import '../widgets/repo_map_view.dart';
import 'home_flow.dart';

/// What [RepoMapFlow] needs from the home screen besides [HomeHost].
abstract interface class RepoMapHost implements HomeHost {
  void openUrl(String url);
}

/// The repository map of a note: its strips, its page and the files a note names.
class RepoMapFlow extends HomeFlow<RepoMapHost> {
  RepoMapFlow(super.home);

  /// Paths of the repositories mapped in [vault], for the files a note names
  /// (Repo map); loaded once per vault and after a map update.
  RepoPathIndex? _repoPaths;

  final repoMapFollower = RepoMapFollower(desktop: isDesktopPlatform);

  Object? _repoPathsVault;

  Future<void> _loadRepoPaths(Vault v) async {
    final index = await loadRepoPathIndex(v.storage);
    if (!mounted || !identical(_repoPathsVault, v)) return;
    rebuild(() => _repoPaths = index);
  }

  /// A one-line strip above a note about a GitHub repository (a clipped page
  /// inside it, or a project's `github`), opening the repository's map.
  Widget repoMapStrip(GitHubRepoRef repo) => Align(
    alignment: Alignment.centerLeft,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: kSpace12),
      child: TextButton.icon(
        key: const Key('note-repo-map'),
        onPressed: () => unawaited(openRepoMap(repo)),
        icon: const Icon(Icons.account_tree_outlined, size: kIconSmall),
        label: Text('Repo map · ${repo.slug}'),
      ),
    ),
  );

  /// Files of mapped repositories that [text] names by path. Starts loading
  /// the vault's path index on first use and rebuilds when it is ready.
  List<RepoFileMention> filesNamedInNote(Vault? v, String text) {
    if (v == null) return const [];
    if (!identical(_repoPathsVault, v)) {
      _repoPathsVault = v;
      _repoPaths = null;
      unawaited(_loadRepoPaths(v));
      return const [];
    }
    return _repoPaths?.mentionsIn(text) ?? const [];
  }

  /// A strip above a note that names files of a mapped repository by path,
  /// opening the map with those files listed first.
  Widget namedFilesStrip(
    GitHubRepoRef repo,
    List<RepoFileMention> named,
    NoteRef note,
  ) => Align(
    alignment: Alignment.centerLeft,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: kSpace12),
      child: TextButton.icon(
        key: ValueKey('note-named-files-${repo.slug}'),
        onPressed: () =>
            unawaited(openRepoMap(repo, named: named, namedBy: note)),
        icon: const Icon(Icons.insert_drive_file_outlined, size: kIconSmall),
        label: Text(
          'Names ${named.length} ${named.length == 1 ? 'file' : 'files'} '
          'in ${repo.slug}',
        ),
      ),
    ),
  );

  /// Titles of the cards that name each file of [repo].
  Map<String, List<String>> _cardsNaming(GitHubRepoRef repo) {
    final out = <String, List<String>>{};
    final current = index;
    if (current == null) return out;
    for (final found in tasksNamingFiles(current)) {
      if (found.repo != repo) continue;
      for (final path in {for (final file in found.files) file.path}) {
        (out[path] ??= []).add(found.task.text);
      }
    }
    return out;
  }

  /// How a board opens a task's file; null outside the Developer extension.
  void Function(GitHubRepoRef, List<RepoFileMention>, NoteRef)?
  get openTaskFiles => workspace.shows(Surface.todayRepoMap)
      ? (repo, files, note) =>
            unawaited(openRepoMap(repo, named: files, namedBy: note))
      : null;

  /// The one update path, for the button and the background follow.
  Future<RepoMap> _runRepoMapUpdate(
    Vault v,
    GitHubClient client,
    GitHubRepoRef repo, {
    void Function(String step)? onStep,
    String? head,
    bool existingOnly = false,
    bool Function()? mayWrite,
  }) async {
    final (map, written) = await updateRepoMap(
      v.storage,
      client,
      repo,
      onStep: onStep,
      head: head,
      existingOnly: existingOnly,
      mayWrite: mayWrite,
    );
    if (written != null && identical(vault, v)) {
      v.restoreWriteMarkers(written, stale: false, pendingSync: true);
      workspace.queueCloudSync();
      unawaited(_loadRepoPaths(v));
    }
    return map;
  }

  /// Brings the vault's saved maps to their default branch (FAST.9).
  Future<void> followRepoMaps() async {
    final v = vault;
    final entry = workspace.entry;
    final registry = vaultRegistry;
    if (v == null || entry == null || registry == null) return;
    bool allowed() =>
        mounted &&
        identical(vault, v) &&
        workspace.shows(Surface.todayRepoMap) &&
        !workspace.syncing &&
        !workspace.rebuilding;
    await repoMapFollower.run(
      storage: v.storage,
      vaultId: entry.id,
      registry: registry,
      allowed: allowed,
      client: workspace.githubClient,
      update: (repo, client, head) => _runRepoMapUpdate(
        v,
        client,
        repo,
        head: head,
        existingOnly: true,
        mayWrite: allowed,
      ),
    );
  }

  Future<void> openRepoMap(
    GitHubRepoRef repo, {
    List<RepoFileMention> named = const [],
    NoteRef? namedBy,
  }) async {
    final v = vault;
    if (v == null) return;
    final saved = await readSavedRepoMap(v.storage, repo);
    if (!context.mounted || !identical(vault, v)) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(repo.slug)),
          body: RepoMapView(
            repo: repo,
            map: saved,
            notes: notesAboutRepo(index?.notes ?? const [], repo),
            named: named,
            namedBy: namedBy,
            cards: _cardsNaming(repo),
            onOpenUrl: home.openUrl,
            onOpenNote: (note) {
              Navigator.pop(context);
              unawaited(openPath(note.path));
            },
            onUpdate: (onStep) async => _runRepoMapUpdate(
              v,
              await workspace.githubClient(),
              repo,
              onStep: onStep,
            ),
          ),
        ),
      ),
    );
  }
}
