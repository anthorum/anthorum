import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/graph.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show
        Claim,
        KnowledgeStatus,
        NoteRef,
        ProposedEntity,
        VaultIndex,
        transliterationVariants,
        weeklyProposals;

import 'graph.dart' show boundGraphForLayout, colorForSlot, clusterLabelOf;

/// What colour means on a map. Append only: saved views store the names.
enum AtlasLens { topic, kind, origin, recency }

/// Node arrangement selected by an atlas map.
enum GraphLayout { force, timeline, tree }

GraphLayout layoutOf(String map) => switch (map) {
  'timeline' => GraphLayout.timeline,
  'structure' => GraphLayout.tree,
  _ => GraphLayout.force,
};

/// Map ids stay as they were; only the labels changed (graph atlas plan).
const atlasMaps = <String, String>{
  'voronoi': 'Territory',
  'conceptMap': 'Topics',
  'allFiles': 'Network',
  'local': 'Neighbourhood',
  'timeline': 'Timeline',
  'structure': 'Structure',
};

const atlasWindows = [7, 30, 45, 90];
const atlasDepths = [1, 2, 3];

const atlasLensLabels = <AtlasLens, String>{
  AtlasLens.topic: 'Topic',
  AtlasLens.kind: 'Kind',
  AtlasLens.origin: 'Origin',
  AtlasLens.recency: 'Recency',
};

/// The graph screen's whole state: map, lens and filters. Owned by the shell
/// so every map reads the same filters.
@immutable
class AtlasState {
  const AtlasState({
    this.map = 'local',
    this.lens = AtlasLens.topic,
    this.hiddenOrigins = const {},
    this.hiddenKinds = const {},
    this.hiddenEdges = const {},
    this.showSuggestions = true,
    this.allProposals = false,
    this.unlinkedOnly = false,
    this.query = '',
    this.windowDays = 45,
    this.depth = 2,
    this.scope = '',
  });

  final String map;
  final AtlasLens lens;
  final Set<NoteOrigin> hiddenOrigins;

  /// Note kinds (`article`, `audio`, ...).
  final Set<String> hiddenKinds;

  /// Edge kinds are hidden when drawn, not removed: toggling one must not
  /// move the nodes.
  final Set<GraphEdgeKind> hiddenEdges;
  final bool showSuggestions;
  final bool allProposals;
  final bool unlinkedOnly;
  final String query;
  final int windowDays;
  final int depth;

  /// Graph Scope (PG.1): a folder prefix such as `projects/thesis/` or
  /// `ext/ux-group/`; the maps show its notes and the notes they link with.
  /// Empty is the whole vault.
  final String scope;

  /// Filters that change which notes are in the graph.
  int get activeFilters =>
      hiddenOrigins.length +
      hiddenKinds.length +
      (unlinkedOnly ? 1 : 0) +
      (scope.isEmpty ? 0 : 1);

  /// Part of the graph cache key: only what changes the built graph.
  int get graphKey => Object.hash(
    Object.hashAllUnordered(hiddenOrigins),
    Object.hashAllUnordered(hiddenKinds),
    showSuggestions,
    allProposals,
    unlinkedOnly,
    windowDays,
    depth,
    scope,
  );

  AtlasState copyWith({
    String? map,
    AtlasLens? lens,
    Set<NoteOrigin>? hiddenOrigins,
    Set<String>? hiddenKinds,
    Set<GraphEdgeKind>? hiddenEdges,
    bool? showSuggestions,
    bool? allProposals,
    bool? unlinkedOnly,
    String? query,
    int? windowDays,
    int? depth,
    String? scope,
  }) => AtlasState(
    map: map ?? this.map,
    lens: lens ?? this.lens,
    hiddenOrigins: hiddenOrigins ?? this.hiddenOrigins,
    hiddenKinds: hiddenKinds ?? this.hiddenKinds,
    hiddenEdges: hiddenEdges ?? this.hiddenEdges,
    showSuggestions: showSuggestions ?? this.showSuggestions,
    allProposals: allProposals ?? this.allProposals,
    unlinkedOnly: unlinkedOnly ?? this.unlinkedOnly,
    query: query ?? this.query,
    windowDays: windowDays ?? this.windowDays,
    depth: depth ?? this.depth,
    scope: scope ?? this.scope,
  );
}

/// One choice in the Scope filter: a Document's folder or a mounted space.
class AtlasScope {
  const AtlasScope(this.label, this.prefix);
  final String label;

  /// Vault path prefix ending in `/`.
  final String prefix;

  @override
  bool operator ==(Object other) =>
      other is AtlasScope && other.label == label && other.prefix == prefix;

  @override
  int get hashCode => Object.hash(label, prefix);
}

/// Scopes worth offering: each Document folder ([documents], label and
/// root) and each mounted space under `ext/<id>/` that holds notes, in that
/// order; folders without notes are left out.
List<AtlasScope> atlasScopes(
  VaultIndex index,
  List<({String label, String root})> documents, {
  Map<String, String> spaceNames = const {},
}) {
  final paths = index.notesByPath.keys;
  final result = <AtlasScope>[];
  final seen = <String>{};
  for (final d in documents) {
    final prefix = '${d.root}/';
    if (!seen.add(prefix)) continue;
    if (paths.any((p) => p.startsWith(prefix))) {
      result.add(AtlasScope(d.label, prefix));
    }
  }
  final spaces = <String>{
    for (final p in paths)
      if (p.startsWith('ext/') && p.indexOf('/', 4) > 4)
        p.substring(4, p.indexOf('/', 4)),
  }.toList()..sort();
  for (final id in spaces) {
    final prefix = 'ext/$id/';
    if (seen.add(prefix)) result.add(AtlasScope(spaceNames[id] ?? id, prefix));
  }
  return result;
}

/// The notes of [scope] and every note one link away from them, either
/// direction: a Document's graph shows the papers and decisions it cites.
/// Links are read from [claims] ([NoteLinks]; the index's own when null).
Set<String> atlasScopePaths(
  VaultIndex index,
  String scope, {
  List<Claim>? claims,
}) {
  final inside = {
    for (final path in index.notesByPath.keys)
      if (path.startsWith(scope)) path,
  };
  final result = {...inside};
  for (final entry in NoteLinks(index, claims: claims).outgoing.entries) {
    for (final to in entry.value) {
      if (inside.contains(to)) result.add(entry.key);
      if (inside.contains(entry.key)) result.add(to);
    }
  }
  result.retainWhere(index.notesByPath.containsKey);
  return result;
}

/// Whether [node] stays at full strength under [query]: true for an empty or
/// blank query; otherwise [node]'s title contains the trimmed query, ignoring case.
bool atlasNodeMatches(GraphNode node, String query) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return true;
  final title = node.title.toLowerCase();
  // Same cross-script rule as note search (W64.55): Стравинский finds Stravinsky.
  return transliterationVariants(
    needle,
  ).any((v) => title.contains(v.toLowerCase()));
}

Set<T> toggled<T>(Set<T> set, T value) =>
    set.contains(value) ? ({...set}..remove(value)) : {...set, value};

bool _keeps(AtlasState atlas, NoteRef note) =>
    !atlas.hiddenKinds.contains(note.kind) &&
    !atlas.hiddenOrigins.contains(originOf(note));

/// The index without hidden origins and kinds, so every map (and Territory's
/// cells) is built from the same notes. [keep] stays even when hidden: the
/// focused note must not vanish from its own Neighbourhood. Returns [index]
/// itself when nothing is hidden, so identity-keyed caches still hit.
VaultIndex filterIndexForAtlas(
  VaultIndex index,
  AtlasState atlas, {
  String? keep,
  List<Claim>? claims,
}) {
  if (atlas.hiddenOrigins.isEmpty &&
      atlas.hiddenKinds.isEmpty &&
      atlas.scope.isEmpty) {
    return index;
  }
  final scoped = atlas.scope.isEmpty
      ? null
      : atlasScopePaths(index, atlas.scope, claims: claims);
  final notes = {
    for (final entry in index.notesByPath.entries)
      if (entry.key == keep ||
          (_keeps(atlas, entry.value) &&
              (scoped == null || scoped.contains(entry.key))))
        entry.key: entry.value,
  };
  return VaultIndex(
    version: index.version,
    queryVersion: index.queryVersion,
    notesByPath: notes,
    backlinksByTarget: {
      for (final entry in index.backlinksByTarget.entries)
        if (notes.containsKey(entry.key))
          entry.key: [
            for (final from in entry.value)
              if (notes.containsKey(from)) from,
          ],
    },
    problems: index.problems,
  );
}

/// Graph-level filters: suggestions and unlinked-only. Origin and kind are
/// applied to the index before the graph is built ([filterIndexForAtlas]).
NoteGraph applyAtlasFilter(NoteGraph graph, AtlasState atlas) {
  var result = graph;
  if (!atlas.showSuggestions &&
      graph.edges.any((e) => e.status == KnowledgeStatus.proposed)) {
    result = NoteGraph(
      nodes: result.nodes,
      edges: [
        for (final edge in result.edges)
          if (edge.status != KnowledgeStatus.proposed) edge,
      ],
    );
  }
  if (atlas.unlinkedOnly) {
    result = restrictNoteGraph(
      result,
      computeGraphStats(result).orphanPaths.toSet(),
    );
  }
  return result;
}

/// How many notes each kind and origin has in [index], for the filter sheet.
({Map<String, int> kinds, Map<NoteOrigin, int> origins}) atlasCounts(
  VaultIndex index,
) {
  final kinds = <String, int>{};
  final origins = <NoteOrigin, int>{};
  for (final note in index.notesByPath.values) {
    kinds.update(note.kind, (n) => n + 1, ifAbsent: () => 1);
    origins.update(originOf(note), (n) => n + 1, ifAbsent: () => 1);
  }
  return (kinds: kinds, origins: origins);
}

/// Fixed hue count for the Kind lens: a kind keeps its colour on every map
/// and every device, whatever other kinds the vault has.
const _kindHues = 12;

int _kindSlot(String kind) =>
    kind.codeUnits.fold(0, (h, c) => (h * 31 + c) & 0x7fffffff) % _kindHues;

/// Node fill under [lens]; null means the map's neutral colour (hubs and days
/// under Kind and Origin, notes outside every community under Topic).
Color? lensColor(
  GraphNode node,
  AtlasLens lens,
  ColorScheme scheme, {
  CommunityMap? communities,
  DateTime? now,
}) {
  switch (lens) {
    case AtlasLens.topic:
      final c = communities;
      if (c == null || c.clusterOrder.isEmpty) return null;
      final label = clusterLabelOf(node, c);
      final slot = label == null ? -1 : c.clusterOrder.indexOf(label);
      return slot < 0
          ? null
          : colorForSlot(slot, c.clusterOrder.length, scheme);
    case AtlasLens.kind:
      if (node.kind != GraphNodeKind.note || node.noteKind.isEmpty) return null;
      return kindColor(node.noteKind, scheme);
    case AtlasLens.origin:
      if (node.kind != GraphNodeKind.note) return null;
      return originColor(node.origin, scheme);
    case AtlasLens.recency:
      if (node.kind != GraphNodeKind.note) return null;
      return scheme.primary.withValues(
        alpha: recencyFade(node.modifiedMillis, now ?? DateTime.now()),
      );
  }
}

/// How present a note is on the map: 1.0 when edited now (or in the future),
/// falling linearly to 0.2 at 365 days; 0.2 when unknown.
double recencyFade(int? modifiedMillis, DateTime now) {
  if (modifiedMillis == null) return _recencyFloor;
  final days =
      (now.millisecondsSinceEpoch - modifiedMillis) /
      Duration.millisecondsPerDay;
  // Written from the floor up so 365 days is exactly the floor.
  return _recencyFloor +
      (1 - _recencyFloor) * (1 - days.clamp(0, _recencyDays) / _recencyDays);
}

const _recencyFloor = 0.2;
const _recencyDays = 365;

Color kindColor(String kind, ColorScheme scheme) =>
    colorForSlot(_kindSlot(kind), _kindHues, scheme);

Color originColor(NoteOrigin origin, ColorScheme scheme) =>
    colorForSlot(origin.index, NoteOrigin.values.length, scheme);

/// Base colour per Territory root cell (cluster label) under [lens]: the
/// colour of the cell's most common kind (Kind lens; ties to the kind that
/// sorts first), most common origin (Origin; ties to the lowest enum index) or
/// primary at the mean [recencyFade] of its notes, 0.2 for a note without a
/// time (Recency). Topic gives an empty map: cells keep their topic colour.
/// A cluster with no note in [index] is left out.
Map<String, Color> territoryLensColors(
  VaultIndex index,
  CommunityMap communities,
  AtlasLens lens,
  ColorScheme scheme, {
  DateTime? now,
}) {
  if (lens == AtlasLens.topic) return const {};
  final byCluster = <String, List<NoteRef>>{};
  for (final entry in communities.noteToCluster.entries) {
    final note = index.notesByPath[entry.key];
    if (note != null) (byCluster[entry.value] ??= []).add(note);
  }
  // Most common key; a tie goes to the smaller one.
  T mostCommon<T extends Comparable<Object>>(Iterable<T> keys) {
    final counts = <T, int>{};
    for (final key in keys) {
      counts[key] = (counts[key] ?? 0) + 1;
    }
    return counts.entries
        .reduce(
          (a, b) =>
              b.value > a.value ||
                  (b.value == a.value && b.key.compareTo(a.key) < 0)
              ? b
              : a,
        )
        .key;
  }

  final at = now ?? DateTime.now();
  return {
    for (final entry in byCluster.entries)
      entry.key: switch (lens) {
        AtlasLens.kind => kindColor(
          mostCommon(entry.value.map((n) => n.kind)),
          scheme,
        ),
        AtlasLens.origin => originColor(
          NoteOrigin.values[mostCommon(
            entry.value.map((n) => originOf(n).index),
          )],
          scheme,
        ),
        _ => scheme.primary.withValues(
          alpha:
              entry.value
                  .map((n) => recencyFade(n.modifiedMillis, at))
                  .reduce((a, b) => a + b) /
              entry.value.length,
        ),
      },
  };
}

/// The graph of [atlas.map] before filtering and bounding: Territory has none, Network and Structure
/// use buildNetworkGraph / buildStructureGraph, Timeline uses atlas.windowDays and readDays (path -> ISO day),
/// Neighbourhood uses atlas.depth hops around [focusPath] (the overview when there is no focus).
NoteGraph buildAtlasMap(
  AtlasState atlas,
  VaultIndex index, {
  String? focusPath,
  Map<String, String> readDays = const {},
  List<(String, String)> pending = const [],
  List<ProposedEntity> proposed = const [],
  List<Claim>? claims,
}) {
  // Overview = the 40 busiest topics; ~200 labelled hubs was unreadable.
  NoteGraph overview() =>
      boundGraphForLayout(buildConceptMap(index), maxNodes: 40, maxEdges: 120);
  final graph = switch (atlas.map) {
    'conceptMap' => overview(),
    // The treemap renders straight from the index; no note graph needed.
    'voronoi' => const NoteGraph(nodes: [], edges: []),
    'allFiles' => buildNetworkGraph(index, claims: claims),
    'structure' => buildStructureGraph(index),
    'timeline' => buildTimelineGraph(
      index,
      readDays,
      windowDays: atlas.windowDays,
    ),
    // No note open yet: a focused view would be empty, show the overview.
    _ when focusPath == null => overview(),
    _ => buildLocalNoteGraph(
      index,
      focusPath,
      hops: atlas.depth,
      pending: pending,
      claims: claims,
    ),
  };
  if (!atlas.showSuggestions ||
      atlas.hiddenKinds.contains('proposed') ||
      proposed.isEmpty) {
    return graph;
  }
  final proposals = atlas.allProposals
      ? proposed
      : weeklyProposals(proposed, const [], DateTime.now());
  final paths = graph.nodes
      .where((node) => node.kind == GraphNodeKind.note)
      .map((node) => node.path)
      .toSet();
  return NoteGraph(
    nodes: [
      ...graph.nodes,
      for (final entity in proposals)
        GraphNode(
          path: 'proposed:${entity.key}',
          title: '${entity.name}?',
          noteKind: 'proposed',
        ),
    ],
    edges: [
      ...graph.edges,
      for (final entity in proposals)
        for (final path in entity.notes)
          if (paths.contains(path))
            GraphEdge(
              from: 'proposed:${entity.key}',
              to: path,
              status: KnowledgeStatus.proposed,
            ),
    ],
  );
}
