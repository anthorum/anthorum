import 'dart:convert';

import 'attention.dart' show loadDecisions;
import 'clusters.dart';
import 'cluster_snapshot.dart';
import 'graph.dart';
import 'models.dart';
import 'settings_file.dart';
import 'storage.dart';
import 'write_turns.dart';

class ClusterStepResult {
  const ClusterStepResult({
    required this.clusterCount,
    required this.proposalCount,
  });

  final int clusterCount;
  final int proposalCount;
}

Future<ClusterStepResult> runClusterStep(
  VaultStorage storage,
  VaultIndex index, {
  required DateTime now,
}) async {
  final next = <String, Set<String>>{};
  for (final entry in computeCommunities(index).tagToCluster.entries) {
    next.putIfAbsent(entry.value, () => <String>{}).add(entry.key);
  }
  Map<String, Set<String>> previous = {};
  // Storages differ in how a missing file fails (FileSystemException, SAF
  // PlatformException, ...), so test for it instead of catching one type.
  try {
    if (await storage.exists(clusterSnapshotPath)) {
      final snapshot = ClusterSnapshot.fromJson(
        _object(await storage.readText(clusterSnapshotPath)),
      );
      // Made by another grouping rule: start over without cards.
      if (snapshot.grouping == kClusterGrouping) previous = snapshot.clusters;
    }
  } on FormatException {
    // Rebuild malformed snapshots.
  }
  final match = matchClusters(previous, next);
  final changes = [
    for (final change in match.changes)
      if (isTopicChange(change, previous, next)) change,
  ];
  final decisions = await _clusterChangeDecisions(storage);
  final liveTags = {for (final s in next.values) ...s};
  // The groups of now that count, each with the label it would like, and those
  // that stay as they were until the person decides.
  final wanted = {
    for (final label in next.keys)
      label: switch (match.stableLabel[label]) {
        final stable? when liveTags.contains(stable) => stable,
        _ => label,
      },
  };
  final asBefore = <String>{};
  for (final change in changes) {
    if (!const {'rename', 'merge', 'split'}.contains(change.kind)) continue;
    final id = _clusterChangeId(change);
    if (decisions.accepted.contains(id)) {
      asBefore.removeAll(change.from);
      for (final label in change.to) {
        if (next.containsKey(label)) wanted[label] = label;
      }
    } else {
      for (final label in change.to) {
        final stable = match.stableLabel[label] ?? label;
        // A stable label whose tag no longer exists in any cluster (e.g. it was
        // dropped from clustering) must not resurrect, and its live cluster
        // must be kept rather than reverted away.
        if (!liveTags.contains(stable)) continue;
        wanted.remove(label);
      }
      for (final label in change.from) {
        if (previous.containsKey(label) && liveTags.contains(label)) {
          asBefore.add(label);
        }
      }
    }
  }
  final clusters = {for (final label in asBefore) label: previous[label]!};
  // Two groups can want one label: the larger part of a split keeps the old
  // one, and the smaller part is led by that very tag. Neither is dropped.
  for (final own in [true, false]) {
    for (final MapEntry(key: label, value: want) in wanted.entries) {
      if ((want == label) != own) continue;
      final free = [want, label, ...next[label]!.toList()..sort()].firstWhere(
        (name) => !clusters.containsKey(name),
        orElse: () => '$label-2',
      );
      clusters[free] = next[label]!;
    }
  }
  final generatedAt = now.toUtc().toIso8601String();
  final snapshot =
      '${const JsonEncoder.withIndent('  ').convert(ClusterSnapshot(generatedAt: generatedAt, clusters: clusters, grouping: kClusterGrouping).toJson())}\n';
  await storage.writeText(clusterSnapshotPath, snapshot);
  await _moveNames(storage, previous, clusters);
  const history = '_system/clusters/history';
  await storage.writeText(
    '$history/${generatedAt.substring(0, 10)}.json',
    snapshot,
  );
  final dated =
      (await storage.list(path: history))
          .where(
            (entry) =>
                !entry.isDirectory &&
                RegExp(
                  r'^\d{4}-\d{2}-\d{2}\.json$',
                ).hasMatch(entry.path.split('/').last),
          )
          .map((entry) => entry.path)
          .toList()
        ..sort();
  for (final path in dated.take(
    dated.length - 60 < 0 ? 0 : dated.length - 60,
  )) {
    await storage.delete(path);
  }
  final proposals = [
    for (final change in changes)
      if (!decisions.rejected.contains(_clusterChangeId(change)) &&
          !decisions.accepted.contains(_clusterChangeId(change)))
        {
          'id': _clusterChangeId(change),
          'kind': change.kind,
          'from': change.from,
          'to': change.to,
        },
  ];
  await storage.writeText(
    '_system/clusters/proposals.json',
    '${const JsonEncoder.withIndent('  ').convert({'schema': 1, 'generated_at': generatedAt, 'changes': proposals})}\n',
  );
  return ClusterStepResult(
    clusterCount: clusters.length,
    proposalCount: proposals.length,
  );
}

/// A name that a person gave to a group goes with the group when its label
/// changes: to the group that has most of its tags now.
Future<void> _moveNames(
  VaultStorage storage,
  Map<String, Set<String>> previous,
  Map<String, Set<String>> clusters,
) async {
  if (!await storage.exists(clusterNamesPath)) return;
  await inWriteTurn(storage, clusterNamesPath, () async {
    final Map<String, Object?>? all;
    try {
      all = await readSettingsMap(storage, clusterNamesPath, schema: 1);
    } on UnreadableSettings {
      return; // Damaged: it stays as it is.
    }
    final names = all?['names'];
    if (names is! Map) return;
    final moved = {...names};
    for (final label in names.keys.toList()) {
      final before = previous[label];
      if (before == null) continue;
      double near(String other) => jaccard(before, clusters[other]!);
      final now = clusters.keys.fold<String?>(
        clusters.containsKey(label) ? label as String : null,
        (best, other) =>
            near(other) > (best == null ? 0 : near(best)) ? other : best,
      );
      if (now == null || now == label || moved.containsKey(now)) continue;
      moved[now] = moved.remove(label);
    }
    if (moved.keys.toSet().containsAll(names.keys)) return;
    await storage.writeText(
      clusterNamesPath,
      '${const JsonEncoder.withIndent('  ').convert({...?all, 'names': moved})}\n',
    );
  });
}

Map _object(String text) => switch (jsonDecode(text)) {
  final Map json => json,
  _ => throw const FormatException('Unsupported cluster snapshot'),
};

/// Whether [change] is worth asking about. A merge counts only when at least
/// two of the topics it joins had two or more tags, and a split only when at
/// least two of its parts do: one tag joining or leaving a topic is the
/// clustering settling, not two topics becoming one, and it is applied
/// without a card.
bool isTopicChange(
  ClusterChange change,
  Map<String, Set<String>> previous,
  Map<String, Set<String>> next,
) {
  int real(List<String> labels, Map<String, Set<String>> clusters) =>
      labels.where((label) => (clusters[label]?.length ?? 0) >= 2).length;
  return switch (change.kind) {
    'merge' => real(change.from, previous) >= 2,
    'split' => real(change.to, next) >= 2,
    _ => true,
  };
}

String _clusterChangeId(ClusterChange change) =>
    '${change.kind}:${change.from.join('+')}->${change.to.join('+')}';

class _ClusterChangeDecisions {
  const _ClusterChangeDecisions(this.accepted, this.rejected);
  final Set<String> accepted;
  final Set<String> rejected;
}

Future<_ClusterChangeDecisions> _clusterChangeDecisions(
  VaultStorage storage,
) async {
  final accepted = <String>{};
  final rejected = <String>{};
  for (final row in await loadDecisions(storage, includeEnrichment: false)) {
    final target = row.target;
    if (row.source != 'clusters' || target == null) continue;
    if (row.action == 'accepted') accepted.add(target);
    if (row.action == 'rejected') rejected.add(target);
  }
  return _ClusterChangeDecisions(accepted, rejected);
}

/// Reads `_system/clusters/history/<from>.json` and `<to>.json` (dates as
/// `YYYY-MM-DD`) and describes the change with [matchClusters], one line per
/// change, in the order of its `changes`: `appeared <label>` (kind `new`),
/// `gone <label>`, `renamed <a> -> <b>`, `merged <a>+<b> -> <c>`,
/// `split <a> -> <b>+<c>` (labels in the order of `from` / `to`). `no changes`
/// when there are none. A missing file throws [ArgumentError] whose message
/// holds the date.
Future<String> clusterDiffReport(
  VaultStorage storage,
  String from,
  String to,
) async {
  Future<ClusterSnapshot> load(String date) async {
    final path = '_system/clusters/history/$date.json';
    if (!await storage.exists(path)) {
      throw ArgumentError('Missing snapshot: $date');
    }
    return ClusterSnapshot.fromJson(_object(await storage.readText(path)));
  }

  final previous = await load(from);
  final next = await load(to);
  final changes = matchClusters(previous.clusters, next.clusters).changes;
  if (changes.isEmpty) return 'no changes';
  return changes
      .map((change) {
        final from = change.from.join('+');
        final to = change.to.join('+');
        return switch (change.kind) {
          'new' => 'appeared $to',
          'gone' => 'gone $from',
          'rename' => 'renamed $from -> $to',
          'merge' => 'merged $from -> $to',
          'split' => 'split $from -> $to',
          _ => throw StateError('Unknown cluster change: ${change.kind}'),
        };
      })
      .join('\n');
}
