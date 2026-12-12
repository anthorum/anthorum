part of '../app_mobile.dart';

extension _RepoMapFlow on _HomeScreenState {
  /// A one-line strip above a note about a GitHub repository (a clipped page
  /// inside it, or a project's `github`), opening the repository's map.
  Widget _repoMapStrip(GitHubRepoRef repo) => Align(
    alignment: Alignment.centerLeft,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: kSpace12),
      child: TextButton.icon(
        key: const Key('note-repo-map'),
        onPressed: () => unawaited(_openRepoMap(repo)),
        icon: const Icon(Icons.account_tree_outlined, size: kIconSmall),
        label: Text('Repo map · ${repo.slug}'),
      ),
    ),
  );

  /// Files of mapped repositories that [text] names by path. Starts loading
  /// the vault's path index on first use and rebuilds when it is ready.
  List<RepoFileMention> _filesNamedInNote(Vault? v, String text) {
    if (v == null) return const [];
    if (!identical(_repoPathsVault, v)) {
      _repoPathsVault = v;
      _repoPaths = null;
      unawaited(_loadRepoPaths(v));
      return const [];
    }
    return _repoPaths?.mentionsIn(text) ?? const [];
  }

  Future<void> _loadRepoPaths(Vault v) async {
    final index = await loadRepoPathIndex(v.storage);
    if (!mounted || !identical(_repoPathsVault, v)) return;
    setState(() => _repoPaths = index);
  }

  /// A strip above a note that names files of a mapped repository by path,
  /// opening the map with those files listed first.
  Widget _namedFilesStrip(GitHubRepoRef repo, List<RepoFileMention> named) =>
      Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: kSpace12),
          child: TextButton.icon(
            key: ValueKey('note-named-files-${repo.slug}'),
            onPressed: () => unawaited(_openRepoMap(repo, named: named)),
            icon: const Icon(
              Icons.insert_drive_file_outlined,
              size: kIconSmall,
            ),
            label: Text(
              'Names ${named.length} ${named.length == 1 ? 'file' : 'files'} '
              'in ${repo.slug}',
            ),
          ),
        ),
      );

  Future<void> _openRepoMap(
    GitHubRepoRef repo, {
    List<RepoFileMention> named = const [],
  }) async {
    final v = vault;
    if (v == null) return;
    final saved = await readSavedRepoMap(v.storage, repo);
    if (!mounted || !identical(vault, v)) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(repo.slug)),
          body: RepoMapView(
            repo: repo,
            map: saved,
            notes: notesAboutRepo(index?.notes ?? const [], repo),
            named: named,
            onOpenUrl: _openUrl,
            onOpenNote: (note) {
              Navigator.pop(context);
              unawaited(_openPath(note.path));
            },
            onUpdate: (onStep) async {
              final (map, written) = await updateRepoMap(
                v.storage,
                await workspace.githubClient(),
                repo,
                onStep: onStep,
              );
              if (written != null && identical(vault, v)) {
                v.restoreWriteMarkers(written, stale: false, pendingSync: true);
                workspace.queueCloudSync();
                unawaited(_loadRepoPaths(v));
              }
              return map;
            },
          ),
        ),
      ),
    );
  }
}
