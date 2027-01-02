const clusterSnapshotPath = '_system/clusters/snapshot.json';

/// The names a person gave to groups, by the label of the group.
const clusterNamesPath = '_system/clusters/names.json';

/// The grouping rule the cluster step uses now. When a snapshot was made by
/// another rule, the step starts over from the new grouping instead of asking
/// about every difference, which would be a wave of cards caused by the
/// app, not by the notes.
const kClusterGrouping = 'cosine-0.2';

/// Portable cluster snapshot format used by the CLI and background worker.
class ClusterSnapshot {
  const ClusterSnapshot({
    required this.generatedAt,
    required this.clusters,
    this.grouping,
  });

  final String generatedAt;
  final Map<String, Set<String>> clusters;

  /// Which grouping rule made the clusters ([kClusterGrouping]); null in
  /// snapshots written before the rule was recorded.
  final String? grouping;

  factory ClusterSnapshot.fromJson(Map value) {
    final clusters = value['clusters'];
    if (value['schema'] != 1 ||
        clusters is! Map ||
        clusters.values.any((tags) => tags is! List)) {
      throw const FormatException('Unsupported cluster snapshot');
    }
    return ClusterSnapshot(
      generatedAt: value['generated_at']?.toString() ?? '',
      grouping: value['grouping']?.toString(),
      clusters: clusters.map(
        (key, tags) => MapEntry(
          key.toString(),
          (tags as List).map((tag) => tag.toString()).toSet(),
        ),
      ),
    );
  }

  Map<String, Object> toJson() => {
    'schema': 1,
    'generated_at': generatedAt,
    'grouping': ?grouping,
    'clusters': {
      for (final key in clusters.keys.toList()..sort())
        key: clusters[key]!.toList()..sort(),
    },
  };
}
