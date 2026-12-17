// Why did the graph group these tags into one topic? Read-only: reads the
// cached index and the current cluster snapshot, writes nothing.
//   dart run tool/cluster_explain.dart <vault> [tag ...]
// Prints, for each cosine floor, how many topics there are and which topic
// each named tag lands in, how many merge cards the Incoming sheet would show,
// and each named tag's strongest neighbours (shared notes, cosine).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:anthorum_core/anthorum_core.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln(
      'usage: dart run tool/cluster_explain.dart <vault> [tag ...]',
    );
    exit(64);
  }
  final storage = LocalVaultStorage(Directory(args.first));
  final index = (await loadVaultIndex(storage))!;
  final tags = args.skip(1).map(normalizeTag).toList();
  var previous = <String, Set<String>>{};
  if (await storage.exists('_system/clusters/snapshot.json')) {
    previous = ClusterSnapshot.fromJson(
      jsonDecode(await storage.readText('_system/clusters/snapshot.json'))
          as Map,
    ).clusters;
  }
  final byTag = tagToNotes(index);
  final promoted = {
    for (final e in byTag.entries)
      if (e.value.length >= kConceptMapMinNotes) e.key: e.value,
  };
  stdout.writeln(
    '${index.notesByPath.length} notes, ${promoted.length} tags on >= '
    '$kConceptMapMinNotes notes, ${previous.length} topics in the snapshot',
  );
  for (final floor in [0.0, 0.05, 0.1, 0.15, 0.2, 0.25]) {
    final c = computeCommunities(index, minCosine: floor);
    final next = <String, Set<String>>{};
    c.tagToCluster.forEach((t, l) => next.putIfAbsent(l, () => {}).add(t));
    final sizes = next.values.map((s) => s.length).toList()
      ..sort((a, b) => b.compareTo(a));
    final changes = matchClusters(previous, next).changes;
    final merges = changes.where((ch) => ch.kind == 'merge').toList();
    final kept = merges.where((ch) => isTopicChange(ch, previous, next));
    stdout.writeln(
      '\ncosine >= $floor: ${next.length} topics, '
      '${sizes.where((s) => s == 1).length} single-tag, biggest ${sizes.take(5).join('/')}; '
      'merge cards ${merges.length} before the filter, ${kept.length} after',
    );
    for (final ch in kept.take(10)) {
      stdout.writeln('  card: ${ch.from.join(' + ')} -> ${ch.to.join()}');
    }
    for (final t in tags) {
      final label = c.tagToCluster[t];
      final members = (next[label] ?? const <String>{}).toList()..sort();
      stdout.writeln(
        '  $t -> ${label ?? '(not grouped)'} '
        '(${members.length} tags: ${members.take(8).join(', ')}'
        '${members.length > 8 ? ', ...' : ''})',
      );
    }
  }
  for (final t in tags) {
    final notes = byTag[t] ?? const <String>{};
    stdout.writeln('\n$t: ${notes.length} notes');
    final rows = <(String, int, double)>[
      for (final e in promoted.entries)
        if (e.key != t)
          (
            e.key,
            e.value.intersection(notes).length,
            notes.isEmpty
                ? 0
                : e.value.intersection(notes).length /
                      math.sqrt(e.value.length * notes.length),
          ),
    ]..removeWhere((r) => r.$2 < 3);
    rows.sort((a, b) => b.$3.compareTo(a.$3));
    for (final r in rows.take(8)) {
      stdout.writeln(
        '  ${r.$1} (${promoted[r.$1]!.length} notes): '
        'shared ${r.$2}, cosine ${r.$3.toStringAsFixed(2)}',
      );
    }
  }
}
