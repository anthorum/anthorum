// Is a repo map current with a checkout on this disk? (GF.7b)

import 'dart:io';

import 'repo_map.dart';

/// A checkout of a mapped repository: its HEAD and the mapped files with
/// uncommitted edits.
typedef RepoCheckout = ({String head, List<String> edited});

/// Checkouts of the repositories in [maps] (keyed like [loadRepoMaps]) found
/// among [dirs]: a directory inside a git work tree whose `origin` is that
/// GitHub repository. Repositories with no such directory are absent; a
/// missing `git` finds none.
Future<Map<String, RepoCheckout>> findRepoCheckouts(
  Map<String, RepoMap> maps,
  Iterable<String> dirs,
) async {
  Future<String?> git(String dir, List<String> args) async {
    try {
      final r = await Process.run('git', ['-C', dir, ...args]);
      return r.exitCode == 0 ? (r.stdout as String).trimRight() : null;
    } on ProcessException {
      return null;
    }
  }

  final out = <String, RepoCheckout>{};
  for (final dir in dirs.toSet()) {
    final top = await git(dir, ['rev-parse', '--show-toplevel']);
    final origin = await git(dir, ['remote', 'get-url', 'origin']);
    if (top == null || origin == null) continue;
    final repo = parseGitHubRepo(
      origin.replaceFirst(RegExp(r'^git@github\.com:'), 'https://github.com/'),
    )?.slug.toLowerCase();
    final map = maps[repo];
    if (repo == null || map == null || out.containsKey(repo)) continue;
    final head = await git(top, ['rev-parse', 'HEAD']);
    if (head == null) continue;
    final mapped = {for (final f in map.files) f.path};
    final status =
        await git(top, ['status', '--porcelain', '--untracked-files=no']) ?? '';
    final edited = [
      for (final line in status.split('\n'))
        if (line.length > 3)
          // `XY path` or `XY old -> new`: the path the map would read now.
          line.substring(3).split(' -> ').last,
    ].where(mapped.contains).toList()..sort();
    out[repo] = (head: head, edited: edited);
  }
  return out;
}

/// The end of the first explore line for [map] once checkouts were looked
/// for: stale against HEAD, uncommitted edits, or not checkable.
String repoCheckoutNote(RepoMap map, RepoCheckout? checkout) {
  if (checkout == null) {
    return 'freshness not checked: no checkout of ${map.repo} on this disk';
  }
  final notes = [
    if (map.commit == null)
      'map has no commit, checkout HEAD ${checkout.head.substring(0, 7)}'
    else if (checkout.head != map.commit)
      'STALE: checkout HEAD ${checkout.head.substring(0, 7)} is not the mapped commit',
    if (checkout.edited.isNotEmpty)
      'STALE: uncommitted edits to ${checkout.edited.length} mapped '
          'file${checkout.edited.length == 1 ? '' : 's'} '
          '(${checkout.edited.take(3).join(', ')}${checkout.edited.length > 3 ? ', ...' : ''})',
  ];
  return notes.isEmpty
      ? 'fresh: checkout HEAD is the mapped commit, no uncommitted edits to mapped files'
      : notes.join('; ');
}
