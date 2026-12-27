import 'package:material_ui/material_ui.dart';

import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/ds/constants.dart';

class EntityTreeNode {
  const EntityTreeNode(this.note, this.children, this.matched);
  final NoteRef note;
  final List<EntityTreeNode> children;
  final bool matched;

  int get matchCount =>
      (matched ? 1 : 0) +
      children.fold(0, (count, child) => count + child.matchCount);
}

/// Builds each parent path independently, including otherwise rootless cycles.
/// [ranked]: [matches] iterates best first (search results), and siblings keep
/// that order by their best match instead of A-Z (1197).
List<EntityTreeNode> buildEntityTree(
  Iterable<NoteRef> notes,
  Set<String> matches, {
  bool ranked = false,
}) {
  final all = notes.toList()..sort((a, b) => a.title.compareTo(b.title));
  final children = childrenByParent(all);
  final hasParent = {
    for (final list in children.values)
      for (final n in list) n.id,
  };
  final visited = <String>{};
  EntityTreeNode? build(NoteRef note, Set<String> path) {
    if (path.contains(note.id)) return null;
    visited.add(note.id);
    final next = {...path, note.id};
    final descendants = <EntityTreeNode>[];
    final sorted = [...?children[note.id]]
      ..sort((a, b) => a.title.compareTo(b.title));
    for (final child in sorted) {
      final node = build(child, next);
      if (node != null) descendants.add(node);
    }
    if (!matches.contains(note.path) && descendants.isEmpty) return null;
    return EntityTreeNode(note, descendants, matches.contains(note.path));
  }

  final roots = <EntityTreeNode>[];
  for (final note in all.where((n) => !hasParent.contains(n.id))) {
    final node = build(note, {});
    if (node != null) roots.add(node);
  }
  for (final note in all) {
    if (!visited.contains(note.id)) {
      final node = build(note, {});
      if (node != null) roots.add(node);
    }
  }
  if (!ranked) return roots;
  final rank = {for (final (i, path) in matches.indexed) path: i};
  final memo = Map<EntityTreeNode, int>.identity();
  int best(EntityTreeNode node) => memo[node] ??= node.children
      .map(best)
      .fold(
        node.matched ? rank[node.note.path]! : matches.length,
        (a, b) => a < b ? a : b,
      );
  List<EntityTreeNode> order(List<EntityTreeNode> nodes) =>
      [
        for (final node in nodes)
          EntityTreeNode(node.note, order(node.children), node.matched),
      ]..sort((a, b) {
        final byRank = best(a).compareTo(best(b));
        return byRank != 0 ? byRank : a.note.title.compareTo(b.note.title);
      });
  return order(roots);
}

class EntityTree extends StatelessWidget {
  const EntityTree({
    super.key,
    required this.nodes,
    required this.onOpen,
    this.expand = false,
    this.reasonFor,
    this.subtitleFor,
  });
  final List<EntityTreeNode> nodes;
  final ValueChanged<String> onOpen;
  final bool expand;

  /// Subtitle for a matched row (kind and why it matched), as in the list.
  final String? Function(String path)? reasonFor;

  /// Says more about a matched row, such as how many pages it holds.
  final String Function(NoteRef note)? subtitleFor;

  Widget _row(BuildContext context, EntityTreeNode node) {
    final note = node.note;
    final title = Text(
      note.title,
      style: node.matched
          ? null
          : TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    );
    final own = subtitleFor?.call(note) ?? '';
    final reason = node.matched
        ? reasonFor?.call(note.path) ?? (own.isEmpty ? null : own)
        : null;
    final subtitle = node.matched
        ? (reason == null ? null : Text(reason))
        : Text(
            'contains ${node.matchCount} match${node.matchCount == 1 ? '' : 'es'}',
          );
    if (node.children.isEmpty) {
      return ListTile(
        leading: Icon(iconForKind(note.kind)),
        title: title,
        subtitle: subtitle,
        onTap: () => onOpen(note.path),
      );
    }
    return ExpansionTile(
      key: ValueKey(
        '${note.path}-$expand-${node.children.map((n) => n.note.path).join('|')}',
      ),
      initiallyExpanded: expand,
      leading: Icon(iconForKind(note.kind)),
      title: InkWell(onTap: () => onOpen(note.path), child: title),
      subtitle: subtitle,
      children: [
        for (final child in node.children)
          Padding(
            padding: const EdgeInsets.only(left: kSpace16),
            child: _row(context, child),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) =>
      Column(children: [for (final node in nodes) _row(context, node)]);
}

/// One button that steps through the views on each tap. The icon is the view
/// on screen now; the tooltip says it and the one a tap switches to.
class EntityTreeToggle extends StatelessWidget {
  const EntityTreeToggle({
    super.key,
    required this.tree,
    required this.onChanged,
  });
  final bool tree;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tree ? 'Tree view, switch to List' : 'List view, switch to Tree',
    icon: Icon(tree ? Icons.account_tree_outlined : Icons.view_list),
    onPressed: () => onChanged(!tree),
  );
}
