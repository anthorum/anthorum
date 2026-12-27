import 'dart:isolate';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/foundation.dart';

import 'package:anthorum_ui/github_client.dart';

/// The repository has no commits yet, so there is nothing to map.
class EmptyRepoError implements Exception {
  const EmptyRepoError();
  @override
  String toString() =>
      'the repository is empty. Push a first commit, then map it.';
}

/// The saved map of [repo], or null when it was never mapped (or the file is
/// unreadable).
Future<RepoMap?> readSavedRepoMap(
  VaultStorage storage,
  GitHubRepoRef repo,
) async {
  final path = repoMapPath(repo);
  try {
    if (!await storage.exists(path)) return null;
    return await _decode(await storage.readText(path));
  } catch (_) {
    return null;
  }
}

/// Throws when the map is there and can't be read: a new one would replace it
/// without knowing what changed since.
Future<String?> _savedText(VaultStorage storage, GitHubRepoRef repo) async {
  final path = repoMapPath(repo);
  return await storage.exists(path) ? await storage.readText(path) : null;
}

/// Big maps (a few megabytes) decode off the UI isolate.
Future<RepoMap> _decode(String text) async => text.length < 256 * 1024
    ? RepoMap.decode(text)
    : Isolate.run(() => RepoMap.decode(text));

Future<RepoMap?> _decodeOrNull(String? text) async {
  try {
    return text == null ? null : await _decode(text);
  } catch (_) {
    return null;
  }
}

/// Pins the default branch's current commit of [repo], maps that snapshot and
/// saves the map in the vault (`_system/derived/repo-map@1/`), so every device
/// and agent reads it without downloading the repository. An unchanged commit
/// keeps the saved map without a download, unless it was built with older
/// extraction rules ([repoMapRules]). A new commit records what changed since
/// the saved one ([RepoMap.change]): files added, removed and changed. The zipball is read in memory and
/// never written to disk. Returns the map and the path written (null when the
/// saved map was still current).
///
/// Nothing is written when the saved map changed on disk since it was read (a
/// sync brought one, or another update finished) or [mayWrite] says no. [head]
/// is the latest commit when the caller already asked for it; [existingOnly]
/// never makes a first map.
Future<(RepoMap, String?)> updateRepoMap(
  VaultStorage storage,
  GitHubClient client,
  GitHubRepoRef repo, {
  void Function(String step)? onStep,
  String? head,
  bool existingOnly = false,
  bool Function()? mayWrite,
}) async {
  onStep?.call('Checking the latest commit');
  final String sha;
  try {
    sha = head ?? await client.commitSha(repo.slug, 'HEAD');
  } on GitHubHttpError catch (error) {
    // GitHub answers 409 for a repository with no commits yet.
    if (error.statusCode == 409) throw const EmptyRepoError();
    rethrow;
  }
  final before = await _savedText(storage, repo);
  final saved = await _decodeOrNull(before);
  if (existingOnly && saved == null) throw StateError('No saved map');
  if (saved != null && saved.commit == sha && saved.rules >= repoMapRules) {
    await writeRepoMapClaimsOffUi(storage, saved);
    return (saved, null);
  }
  onStep?.call('Downloading');
  final zip = await client.downloadZipball(repo.slug, sha);
  onStep?.call('Mapping');
  final slug = repo.slug;
  final previous = saved?.encode();
  final today = DateTime.now().toIso8601String().substring(0, 10);
  final encoded = await Isolate.run(() {
    final (files, tooBig) = readRepoZip(zip);
    final map = buildRepoMap(files, repo: slug, commit: sha, skipped: tooBig)
      ..at = today;
    map.dead = findDeadCode(files, map).certain;
    if (previous != null) {
      final before = RepoMap.decode(previous);
      // A new commit records what changed; a rebuild on the same commit
      // (newer rules) keeps the change it already had.
      map.change = before.commit == sha
          ? before.change
          : diffRepoMaps(before, map);
    }
    return map.encode();
  });
  for (final dir in const ['_system', '_system/derived', repoMapDir]) {
    if (!await storage.exists(dir)) await storage.createDirectory(dir);
  }
  final path = repoMapPath(repo);
  final current = await _savedText(storage, repo);
  if (current != before || !(mayWrite?.call() ?? true)) {
    return (await _decodeOrNull(current) ?? await _decode(encoded), null);
  }
  await storage.writeText(path, encoded);
  final map = await _decode(encoded);
  await writeRepoMapClaimsOffUi(storage, map);
  return (map, path);
}

/// Writes the graph claims of [map] (docs/graph-format.md section 2), built
/// off the UI isolate. Claims stay on this device, so a map synced from
/// another device gets its claims here too. A failure is logged and never
/// undoes the map.
Future<void> writeRepoMapClaimsOffUi(VaultStorage storage, RepoMap map) async {
  try {
    final at = map.at ?? DateTime.now().toIso8601String().substring(0, 10);
    final files = await Isolate.run(() => repoMapClaimFiles(map, at: at));
    await writeRepoClaimFiles(storage, map.repo, files);
  } catch (error) {
    debugPrint('Repo map claims for ${map.repo} not written: $error');
  }
}

/// Notes about [repo]: projects naming it in `github`, clipped pages whose
/// `url` is inside it. Sorted by title.
List<NoteRef> notesAboutRepo(Iterable<NoteRef> notes, GitHubRepoRef repo) =>
    notes.where((note) => repoOfProperties(note.properties) == repo).toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

/// File paths of every repository mapped in the vault, for linking the files
/// a note names ([RepoPathIndex.mentionsIn]): read from the repository's
/// claim files when they were made from the saved map (GF.3c), else from the
/// map. Big maps are decoded off the UI isolate; an unreadable map is
/// skipped.
Future<RepoPathIndex> loadRepoPathIndex(VaultStorage storage) async {
  final index = RepoPathIndex();
  if (!await storage.exists(repoMapDir)) return index;
  final entries = await storage.list(path: repoMapDir);
  for (final entry in entries) {
    if (entry.isDirectory || !entry.path.endsWith('.json')) continue;
    try {
      final text = await storage.readText(entry.path);
      final big = text.length >= 256 * 1024;
      // Small maps decode in place; big ones (a large repository is a few
      // megabytes) off the UI isolate, so twice there rather than copying
      // the decoded map between isolates.
      List<String> areaFiles() {
        final map = RepoMap.decode(text);
        return [
          for (final area in {for (final f in map.files) f.area})
            repoAreaClaimPath(map.repo, area),
        ];
      }

      final claimTexts = <String, String?>{};
      for (final path in big ? await Isolate.run(areaFiles) : areaFiles()) {
        claimTexts[path] = await storage.exists(path)
            ? await storage.readText(path)
            : null;
      }
      (String, List<String>) read() {
        final map = RepoMap.decode(text);
        return (
          map.repo,
          repoPathsFromClaims(map, claimTexts) ??
              [for (final f in map.files) f.path],
        );
      }

      final (repo, paths) = big ? await Isolate.run(read) : read();
      index.add(repo, paths);
    } catch (_) {
      continue;
    }
  }
  return index;
}
