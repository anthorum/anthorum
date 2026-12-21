import 'package:anthorum_core/anthorum_core.dart' show VaultIndex;

/// A hand-built [index] that lists only `backlinksByTarget`: gives each
/// source note the outgoing links (target ids) the scanner would have read
/// them from, since the graph reads links from note claims (GF.3b).
VaultIndex withOutgoingLinks(VaultIndex index) {
  final out = <String, List<String>>{};
  index.backlinksByTarget.forEach((target, sources) {
    final id = index.notesByPath[target]?.id ?? target;
    for (final source in sources) {
      (out[source] ??= []).add(id);
    }
  });
  return VaultIndex(
    notesByPath: {
      for (final entry in index.notesByPath.entries)
        entry.key: entry.value.copyWith(
          outgoingLinks: [...entry.value.outgoingLinks, ...?out[entry.key]],
        ),
    },
    backlinksByTarget: index.backlinksByTarget,
    problems: index.problems,
  );
}
