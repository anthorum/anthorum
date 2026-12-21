// Is a repo map current with a checkout on this disk? (GF.7b)

import 'dart:io';

import 'repo_map.dart';

/// A checkout of a mapped repository: its HEAD and the mapped files with
/// uncommitted edits.
/// [edited] is null when `git status` failed.
typedef RepoCheckout = ({String head, List<String>? edited});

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
    // -z: paths unquoted; a rename or copy is `XY new` then `old`.
    final status = await git(top, [
      'status',
      '--porcelain',
      '-z',
      '--untracked-files=no',
    ]);
    final paths = <String>{};
    if (status != null) {
      final entries = status.split('\u0000');
      for (var i = 0; i < entries.length; i++) {
        final entry = entries[i];
        if (entry.length < 4) continue;
        paths.add(entry.substring(3));
        if ('RC'.contains(entry[0]) && i + 1 < entries.length) {
          paths.add(entries[++i]);
        }
      }
    }
    out[repo] = (
      head: head,
      edited: status == null
          ? null
          : (paths.where(mapped.contains).toList()..sort()),
    );
  }
  return out;
}

/// The end of the first explore line for [map] once checkouts were looked
/// for: stale against HEAD, uncommitted edits, or not checkable.
String repoCheckoutNote(RepoMap map, RepoCheckout? checkout) {
  if (checkout == null) {
    return 'freshness not checked: no checkout of ${map.repo} on this disk';
  }
  final edited = checkout.edited;
  final notes = [
    if (map.commit == null)
      'map has no commit, checkout HEAD ${checkout.head.substring(0, 7)}'
    else if (checkout.head != map.commit)
      'STALE: checkout HEAD ${checkout.head.substring(0, 7)} is not the mapped commit',
    if (edited == null)
      'uncommitted edits not checked (git status failed)'
    else if (edited.isNotEmpty)
      'STALE: uncommitted edits to ${edited.length} mapped '
          'file${edited.length == 1 ? '' : 's'} '
          '(${edited.take(3).join(', ')}${edited.length > 3 ? ', ...' : ''})',
  ];
  return notes.isEmpty && edited != null
      ? 'fresh: checkout HEAD is the mapped commit, no uncommitted edits to mapped files'
      : notes.join('; ');
}
