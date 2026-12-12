import 'dart:isolate';

import 'package:tylog_core/tylog_core.dart';

import 'github/github_client.dart';

/// The saved map of [repo], or null when it was never mapped (or the file is
/// unreadable).
Future<RepoMap?> readSavedRepoMap(
  VaultStorage storage,
  GitHubRepoRef repo,
) async {
  final path = repoMapPath(repo);
  try {
    if (!await storage.exists(path)) return null;
    return RepoMap.decode(await storage.readText(path));
  } catch (_) {
    return null;
  }
}

/// Pins the default branch's current commit of [repo], maps that snapshot and
/// saves the map in the vault (`_system/derived/repo-map@1/`), so every device
/// and agent reads it without downloading the repository. An unchanged commit
/// keeps the saved map without a download, unless it was built with older
/// extraction rules ([repoMapRules]). The zipball is read in memory and
/// never written to disk. Returns the map and the path written (null when the
/// saved map was still current).
Future<(RepoMap, String?)> updateRepoMap(
  VaultStorage storage,
  GitHubClient client,
  GitHubRepoRef repo, {
  void Function(String step)? onStep,
}) async {
  onStep?.call('Checking the latest commit');
  final sha = await client.commitSha(repo.slug, 'HEAD');
  final saved = await readSavedRepoMap(storage, repo);
  if (saved != null && saved.commit == sha && saved.rules >= repoMapRules) {
    return (saved, null);
  }
  onStep?.call('Downloading');
  final zip = await client.downloadZipball(repo.slug, sha);
  onStep?.call('Mapping');
  final slug = repo.slug;
  final encoded = await Isolate.run(() {
    final (files, tooBig) = readRepoZip(zip);
    return buildRepoMap(
      files,
      repo: slug,
      commit: sha,
      skipped: tooBig,
    ).encode();
  });
  for (final dir in const ['_system', '_system/derived', repoMapDir]) {
    if (!await storage.exists(dir)) await storage.createDirectory(dir);
  }
  final path = repoMapPath(repo);
  await storage.writeText(path, encoded);
  return (RepoMap.decode(encoded), path);
}

/// Notes about [repo]: projects naming it in `github`, clipped pages whose
/// `url` is inside it. Sorted by title.
List<NoteRef> notesAboutRepo(Iterable<NoteRef> notes, GitHubRepoRef repo) =>
    notes.where((note) => repoOfProperties(note.properties) == repo).toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
