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
            unawaited(_openRepoMap(repo, named: named, namedBy: note)),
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
  get _openTaskFiles => workspace.shows(Surface.todayRepoMap)
      ? (repo, files, note) =>
            unawaited(_openRepoMap(repo, named: files, namedBy: note))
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
  Future<void> _followRepoMaps() async {
    final v = vault;
    final entry = workspace.entry;
    final registry = vaultRegistry;
    if (v == null || entry == null || registry == null) return;
    bool allowed() =>
        mounted &&
        identical(vault, v) &&
        workspace.enabledExtensions.value.contains('dev') &&
        !workspace.syncing &&
        !workspace.rebuilding;
    await _repoMapFollower.run(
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

  Future<void> _openRepoMap(
    GitHubRepoRef repo, {
    List<RepoFileMention> named = const [],
    NoteRef? namedBy,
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
            namedBy: namedBy,
            cards: _cardsNaming(repo),
            onOpenUrl: _openUrl,
            onOpenNote: (note) {
              Navigator.pop(context);
              unawaited(_openPath(note.path));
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
