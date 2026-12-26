import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:anthorum_core/anthorum_core.dart';
import '../index_views.dart';
import '../vault.dart';
import '../controlled_editor.dart';
import 'package:anthorum_ui/kind_registry.dart';
import 'package:anthorum_ui/github_client.dart';

String? issueGithubRepo(IssueRef issue, VaultIndex index) {
  // One list for all cards of a board: the first note by id, title or alias.
  final byName = index.view('pages by name', () {
    final names = <String, NoteRef>{};
    for (final note in index.notesByPath.values) {
      for (final name in [note.id, note.title, ...note.aliases]) {
        names.putIfAbsent(name, () => note);
      }
    }
    return names;
  });
  final queue = <String>[issue.projectId];
  final seen = <String>{};
  while (queue.isNotEmpty) {
    final id = queue.removeAt(0);
    if (!seen.add(id)) continue;
    final note = byName[id];
    if (note == null) continue;
    final repo = note.properties['github'];
    if (repo is String && RegExp(r'^[^/\s]+/[^/\s]+$').hasMatch(repo)) {
      return repo;
    }
    queue.addAll(note.partOf);
  }
  return null;
}

Future<void> sendIssueToGithub({
  required IssueRef issue,
  required String repo,
  required Vault vault,
  required Future<GitHubClient> Function() githubClient,
  required Future<bool> Function(String, String Function(String)) mutateNote,
}) async {
  final registry = await readKindRegistry(vault.storage);
  final entry = registry[issue.marker];
  final label = entry is Map && entry['github_label'] is String
      ? entry['github_label'] as String
      : githubIssueMarkers[issue.marker] ?? issue.marker;
  final date = DateTime.now().toIso8601String().substring(0, 10);
  final lineHash = sha256.convert(utf8.encode(issue.text)).toString();
  final lines = await vault.storage.exists(issue.notePath)
      ? (await vault.storage.readText(issue.notePath)).split('\n')
      : <String>[issue.text];
  final occurrence = lines
      .take(issue.line)
      .where((line) => line == issue.text)
      .length;
  final legacyMarker = 'tylog-issue: ${issue.notePath}#$lineHash';
  final marker = '$legacyMarker:${issue.line}:$occurrence';
  // The repository can be public: the issue names no page, only a hash of it.
  final publicMarker = 'anthorum-issue: ${sha256.convert(utf8.encode(marker))}';
  final client = await githubClient();
  final recoveryPath = '.anthorum/github-issues.json';
  final recovery = await readSettingsMap(vault.storage, recoveryPath) ?? {};
  final recoveryKey = '$repo|$marker';
  int? number = (recovery[recoveryKey] as num?)?.toInt();
  final legacyKey = '$repo|$legacyMarker';
  final comparableLines = lines.where(
    (line) =>
        line == issue.text ||
        line.replaceAll(
              RegExp(
                r'\s*#metadata\(\(\s*"tylog-issue-gh"\s*:\s*\d+\s*,?\s*\)\)',
              ),
              '',
            ) ==
            issue.text,
  );
  if (number == null && comparableLines.length == 1) {
    number = (recovery.remove(legacyKey) as num?)?.toInt();
  }
  if (number == null) {
    try {
      final matches = await client.searchIssues(repo, publicMarker);
      if (matches.isNotEmpty) {
        number = (matches.first['number'] as num).toInt();
      }
    } catch (_) {
      // Search is best-effort; creation can still succeed.
    }
  }
  if (number == null) {
    final result = await client.createIssue(
      repo,
      issuePreview(issue.text),
      'From Anthorum, $date\n\n$publicMarker',
      [label],
    );
    number = (result['number'] as num).toInt();
  }
  recovery[recoveryKey] = number;
  await vault.storage.createDirectory('.anthorum');
  await vault.storage.writeText(recoveryPath, jsonEncode(recovery));
  if (!await mutateNote(
    issue.notePath,
    (s) => setIssueGithubNumber(s, issue, number!),
  )) {
    throw StateError('Issue could not be saved');
  }
  await appendDecisions(vault.storage, 'github', [
    Decision(
      at: DateTime.now().toIso8601String(),
      device: 'github',
      item: issue.notePath,
      source: 'issue',
      action: 'sent',
      target: '$repo#$number',
    ),
  ]);
}

/// SC.5b (ADR 0005): closes the GitHub issue of a line marked done (`@done`),
/// only while GitHub still shows it open; a reopened or already closed issue
/// is left alone. Returns what happened, for the snack.
Future<String> closeIssueOnGithub({
  required IssueRef issue,
  required String repo,
  required Future<GitHubClient> Function() githubClient,
}) async {
  final number = issue.githubNumber;
  if (number == null || issue.status != 'done') {
    return 'This line has no GitHub issue to close';
  }
  final client = await githubClient();
  final current = await client.issue(repo, number);
  if (current['state'] == 'closed') return 'Issue #$number is already closed';
  await client.closeIssue(repo, number);
  return 'Closed #$number on GitHub';
}
