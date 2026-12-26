import 'dart:isolate';

import 'package:anthorum_core/anthorum_core.dart';

import 'package:anthorum_ui/github_client.dart';

/// Keeps the saved repo maps of the open vault on their default branch
/// (FAST.9), so a map does not go stale until someone presses Update.
///
/// Requests to GitHub, per device: one head-commit check per mapped
/// repository every [interval], so at most 4 a day each while the app is
/// open. A new commit adds one zipball download. Without a saved map, or
/// signed out, there are none.
class RepoMapFollower {
  RepoMapFollower({required this.desktop, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  static const interval = Duration(hours: 6);

  /// Maps follow on computers only.
  final bool desktop;
  final DateTime Function() _now;
  bool _running = false;

  /// Checks each due repository, one at a time. [allowed] (extension on, no
  /// sync running) is asked again before every repository. [update] is the
  /// Update button's path; it runs only when the head differs from the
  /// map's commit. [prefs] are kept per device, not in the vault, and
  /// [keepPrefs] replaces all of them. Failures are silent and wait for the next [interval].
  Future<void> run({
    required VaultStorage storage,
    required String vaultId,
    required Map<String, String> Function() prefs,
    required Future<void> Function(Map<String, String> all) keepPrefs,
    required bool Function() allowed,
    required Future<GitHubClient> Function() client,
    required Future<void> Function(
      GitHubRepoRef repo,
      GitHubClient client,
      String head,
    )
    update,
  }) async {
    if (!desktop || _running || !allowed()) return;
    _running = true;
    try {
      // The last check is per device (vaults.json), never in the synced vault.
      final prefix = 'repoMap.checked.$vaultId|';
      String key(GitHubRepoRef repo) => '$prefix${repo.slug.toLowerCase()}';
      bool due(GitHubRepoRef repo) {
        final last = DateTime.tryParse(prefs()[key(repo)] ?? '');
        if (last == null) return true;
        final since = _now().difference(last);
        return since.isNegative || since >= interval;
      }

      if (!await storage.exists(repoMapDir)) return;
      final repos = [
        for (final entry in await storage.list(path: repoMapDir))
          if (!entry.isDirectory) ?_repoOf(entry.path.split('/').last),
      ];
      // A map that is gone takes its last check with it.
      final keys = {for (final repo in repos) key(repo)};
      bool gone(String k) => k.startsWith(prefix) && !keys.contains(k);
      if (prefs().keys.any(gone)) {
        await keepPrefs({
          for (final e in prefs().entries)
            if (!gone(e.key)) e.key: e.value,
        });
      }
      GitHubClient? github;
      for (final repo in repos) {
        if (!due(repo)) continue;
        if (!allowed()) return;
        github ??= await client();
        if (github.token == null) return;
        try {
          await keepPrefs({...prefs(), key(repo): _now().toIso8601String()});
          final commit = await _commitOf(
            await storage.readText(repoMapPath(repo)),
          );
          if (commit == null) continue;
          final head = await github.commitSha(repo.slug, 'HEAD');
          if (head == commit || !allowed()) continue;
          await update(repo, github, head);
        } catch (_) {
          // Offline, rate limited or unreadable: the next interval retries.
        }
      }
    } catch (_) {
      // A background check never gets in the way.
    } finally {
      _running = false;
    }
  }
}

/// `owner__name.json`; an owner has no underscore.
GitHubRepoRef? _repoOf(String file) => file.endsWith('.json')
    ? parseGitHubRepo(
        file.substring(0, file.length - 5).replaceFirst('__', '/'),
      )
    : null;

/// The commit a saved map was made from; big maps decode off the UI isolate.
Future<String?> _commitOf(String text) async => text.length < 256 * 1024
    ? RepoMap.decode(text).commit
    : Isolate.run(() => RepoMap.decode(text).commit);
