import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/desktop.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/github_client.dart' show GitHubClient;
import 'package:anthorum_ui/repo_maps.dart';
import 'package:material_ui/material_ui.dart';

import 'repo_map_follow.dart';
import 'repo_map_service.dart';
import 'repo_map_view.dart';

/// The repository map of a note: its strips, its page and the files a note names.
class RepoMapFlow implements RepoMaps {
  RepoMapFlow(this._host) {
    // Maps follow their default branch (FAST.9). The first tick is well after
    // startup; a tick asks GitHub only for a map not checked in 6 hours.
    if (_follower.desktop && _host.onDevice) {
      _timer = Timer.periodic(
        const Duration(minutes: 5),
        (_) => unawaited(_followRepoMaps()),
      );
    }
  }

  final RepoMapHost _host;

  Timer? _timer;

  @override
  void dispose() => _timer?.cancel();

  /// Paths of the repositories mapped in the open vault, for the files a note names
  /// (Repo map); loaded once per vault and after a map update.
  RepoPathIndex? _repoPaths;

  final _follower = RepoMapFollower(desktop: isDesktopPlatform);

  VaultStorage? _repoPathsVault;

  Future<void> _loadRepoPaths(VaultStorage v) async {
    final index = await loadRepoPathIndex(v);
    if (!_host.mounted || !identical(_repoPathsVault, v)) return;
    _host.rebuild(() => _repoPaths = index);
  }

  @override
  List<Widget> strips(NoteRef note, String text) {
    if (!_host.repoMapsOn) return const [];
    final own = repoOfProperties(note.properties);
    final named = _filesNamedInNote(_host.openStorage, text);
    return [
      if (own != null) _repoMapStrip(own),
      for (final repo in {for (final m in named) m.repo})
        _namedFilesStrip(
          GitHubRepoRef(repo.split('/').first, repo.split('/').last),
          [
            for (final m in named)
              if (m.repo == repo) m,
          ],
          note,
        ),
    ];
  }

  /// A one-line strip above a note about a GitHub repository (a clipped page
  /// inside it, or a project's `github`), opening the repository's map.
  Widget _repoMapStrip(GitHubRepoRef repo) => Align(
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
  List<RepoFileMention> _filesNamedInNote(VaultStorage? v, String text) {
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
  Widget _namedFilesStrip(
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
    final current = _host.openIndex;
    if (current == null) return out;
    for (final found in tasksNamingFiles(current)) {
      if (found.repo != repo) continue;
      for (final path in {for (final file in found.files) file.path}) {
        (out[path] ??= []).add(found.task.text);
      }
    }
    return out;
  }

  @override
  void Function(GitHubRepoRef, List<RepoFileMention>, NoteRef)?
  get openTaskFiles => _host.repoMapsOn
      ? (repo, files, note) =>
            unawaited(openRepoMap(repo, named: files, namedBy: note))
      : null;

  /// The one update path, for the button and the background follow.
  Future<RepoMap> _runRepoMapUpdate(
    VaultStorage v,
    GitHubClient client,
    GitHubRepoRef repo, {
    void Function(String step)? onStep,
    String? head,
    bool existingOnly = false,
    bool Function()? mayWrite,
  }) async {
    final (map, written) = await updateRepoMap(
      v,
      client,
      repo,
      onStep: onStep,
      head: head,
      existingOnly: existingOnly,
      mayWrite: mayWrite,
    );
    if (written != null && identical(_host.openStorage, v)) {
      _host.mapWritten(v, written);
      unawaited(_loadRepoPaths(v));
    }
    return map;
  }

  /// Brings the vault's saved maps to their default branch (FAST.9).
  Future<void> _followRepoMaps() async {
    final v = _host.openStorage;
    final id = _host.openVaultId;
    if (v == null || id == null) return;
    bool allowed() =>
        _host.mounted &&
        identical(_host.openStorage, v) &&
        _host.repoMapsOn &&
        !_host.vaultBusy;
    await _follower.run(
      storage: v,
      vaultId: id,
      prefs: () => _host.listPrefs,
      keepPrefs: _host.replaceListPrefs,
      allowed: allowed,
      client: _host.githubClient,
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

  @override
  Future<void> openRepoMap(
    GitHubRepoRef repo, {
    List<RepoFileMention> named = const [],
    NoteRef? namedBy,
  }) async {
    final v = _host.openStorage;
    if (v == null) return;
    final saved = await readSavedRepoMap(v, repo);
    if (!_host.context.mounted || !identical(_host.openStorage, v)) return;
    await Navigator.of(_host.context).push(
      // Surface: todayRepoMap
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(repo.slug)),
          body: RepoMapView(
            repo: repo,
            map: saved,
            notes: notesAboutRepo(_host.notes, repo),
            named: named,
            namedBy: namedBy,
            cards: _cardsNaming(repo),
            onOpenUrl: _host.openUrl,
            onOpenNote: (note) {
              Navigator.pop(context);
              unawaited(_host.openPath(note.path));
            },
            onUpdate: (onStep) async => _runRepoMapUpdate(
              v,
              await _host.githubClient(),
              repo,
              onStep: onStep,
            ),
          ),
        ),
      ),
    );
  }
}
