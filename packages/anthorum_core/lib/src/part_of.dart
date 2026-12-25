import 'table/cell_codec.dart';

/// Writers store the `[[id|Title]]` form while this is true, the default.
bool partOfWritesLinks = true;

/// The targets (id, title or alias) in a header `part_of` value: a string or a list whose items are bare, `[[Title]]` or `[[id|Title]]`.
List<String> partOfTargets(Object? raw) {
  final items = raw is String
      ? [raw]
      : raw is List
      ? raw
      : [];
  final targets = <String>{};
  for (final item in items) {
    if (item is! String) continue;
    if (item.contains('[[')) {
      targets.addAll(entityLinks(item).map((link) => link.target));
    } else {
      final target = item.trim();
      if (target.isNotEmpty) targets.add(target);
    }
  }
  return targets.toList();
}

/// What a writer stores for [targets]; [resolve] maps a target to its note id and title, or null.
List<String> partOfValue(
  Iterable<String> targets,
  ({String id, String title})? Function(String target) resolve,
) {
  if (!partOfWritesLinks) return targets.toSet().toList();

  final resolvedIds = <String>{};
  final unresolvedTargets = <String>{};
  final values = <String>[];
  for (final target in targets) {
    final note = resolve(target);
    if (note != null) {
      if (resolvedIds.add(note.id)) {
        values.add(entityLinkText(note.id, note.title));
      }
    } else if (unresolvedTargets.add(target)) {
      values.add('[[$target]]');
    }
  }
  return values;
}
