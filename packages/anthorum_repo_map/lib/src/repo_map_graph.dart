import 'dart:math' as math;

import 'package:anthorum_core/anthorum_core.dart';

/// Node ids in a repo map graph: an area, a group of collapsed areas, a file.
const repoGraphArea = 'area:';
const repoGraphGroup = 'group:';
const repoGraphFile = 'file:';
const repoGraphRepo = 'repo:';

/// Areas drawn on their own before the rest collapse into groups.
const repoGraphMainAreas = 18;

/// The same on a narrow screen, where more dots would lie on each other.
const repoGraphMainAreasNarrow = 8;

/// Files an expanded area shows, most imported first.
const repoGraphFilesPerArea = 12;

/// The areas a repo map graph draws one by one, and the groups the rest fold
/// into: by top folder (`lib (6 more)`), and one group for folders with no
/// code (screenshots, audits, assets) and, on a narrow screen, for the small
/// folders that are alone in theirs.
class RepoGraphPlan {
  RepoGraphPlan(this.main, this.groups);
  final List<RepoArea> main;

  /// Group name -> its areas.
  final Map<String, List<RepoArea>> groups;

  /// The node an area is drawn in when it is folded, or itself.
  String nodeOf(RepoArea area, Set<String> expanded) {
    for (final entry in groups.entries) {
      if (entry.value.contains(area) &&
          !expanded.contains('$repoGraphGroup${entry.key}')) {
        return '$repoGraphGroup${entry.key}';
      }
    }
    return '$repoGraphArea${area.id}';
  }
}

const _noCodeGroup = 'Other folders';

RepoGraphPlan planRepoGraph(RepoMap map, {bool narrow = false}) {
  final most = narrow ? repoGraphMainAreasNarrow : repoGraphMainAreas;
  if (map.areas.length <= most + 1) {
    return RepoGraphPlan(map.areas, const {});
  }
  final degree = <String, int>{};
  for (final e in map.areaEdges) {
    degree[e.from] = (degree[e.from] ?? 0) + e.count;
    degree[e.to] = (degree[e.to] ?? 0) + e.count;
  }
  // Code areas ranked by size and by how much they import or are imported.
  final ranked =
      [
        for (final a in map.areas)
          if (a.langs.isNotEmpty) a,
      ]..sort((a, b) {
        final sa = a.files + 2 * (degree[a.id] ?? 0);
        final sb = b.files + 2 * (degree[b.id] ?? 0);
        return sb != sa ? sb.compareTo(sa) : a.id.compareTo(b.id);
      });
  final main = ranked.take(most).toSet();
  final groups = <String, List<RepoArea>>{};
  for (final a in map.areas) {
    if (main.contains(a)) continue;
    final name = a.langs.isEmpty ? _noCodeGroup : a.id.split('/').first;
    (groups[name] ??= []).add(a);
  }
  // A group of one is just that area; on a narrow screen it joins the others.
  for (final name in [...groups.keys]) {
    if (groups[name]!.length == 1 && name != _noCodeGroup) {
      final alone = groups.remove(name)!.single;
      if (narrow) {
        (groups[_noCodeGroup] ??= []).add(alone);
      } else {
        main.add(alone);
      }
    }
  }
  return RepoGraphPlan([
    for (final a in map.areas)
      if (main.contains(a)) a,
  ], groups);
}

/// The graph the map page draws with the app's graph view: areas sized by
/// files and linked where one imports the other; folded groups; and, for
/// each id in [expanded], its members (a group's areas, an area's most
/// imported files with the imports between them).
///
/// The repository itself is a hub every top node is part of, so the map
/// reads as a piece of the knowledge graph: [notes] about the repository
/// (its project, a clipped page) hang off the hub, and the files [named] by
/// the note the map was opened from are drawn and linked from [namedBy].
NoteGraph repoMapGraph(
  RepoMap map,
  Set<String> expanded, {
  List<NoteRef> notes = const [],
  NoteRef? namedBy,
  List<String> named = const [],
  bool narrow = false,
}) {
  final plan = planRepoGraph(map, narrow: narrow);
  final nodes = <String, GraphNode>{};
  final shown = <RepoArea>[
    ...plan.main,
    for (final e in plan.groups.entries)
      if (expanded.contains('$repoGraphGroup${e.key}')) ...e.value,
  ];
  for (final area in shown) {
    final id = '$repoGraphArea${area.id}';
    nodes[id] = GraphNode(
      path: id,
      title: area.id,
      kind: GraphNodeKind.concept,
      count: area.files,
    );
  }
  for (final e in plan.groups.entries) {
    final id = '$repoGraphGroup${e.key}';
    if (expanded.contains(id)) continue;
    final more = e.value.length;
    nodes[id] = GraphNode(
      path: id,
      title: e.key == _noCodeGroup
          ? '$_noCodeGroup ($more)'
          : '${e.key} ($more more)',
      kind: GraphNodeKind.concept,
      count: e.value.fold(0, (s, a) => s + a.files),
    );
  }
  final areaById = {for (final a in map.areas) a.id: a};
  final weights = <String, int>{};
  void link(String from, String to, int count) {
    if (from == to) return;
    final key = '$from\u0000$to';
    weights[key] = (weights[key] ?? 0) + count;
  }

  for (final e in map.areaEdges) {
    final from = areaById[e.from], to = areaById[e.to];
    if (from == null || to == null) continue;
    link(plan.nodeOf(from, expanded), plan.nodeOf(to, expanded), e.count);
  }
  final edges = <GraphEdge>[
    for (final entry in weights.entries)
      GraphEdge(
        from: entry.key.split('\u0000')[0],
        to: entry.key.split('\u0000')[1],
        weight: entry.value,
      ),
  ];
  // Expanded areas show their most imported files.
  final fileNodes = <String>{};
  for (final area in shown) {
    final areaId = '$repoGraphArea${area.id}';
    if (!expanded.contains(areaId)) continue;
    final files =
        map.files.where((f) => f.area == area.id && isCodeLang(f.lang)).toList()
          ..sort(
            (a, b) => b.importedBy != a.importedBy
                ? b.importedBy.compareTo(a.importedBy)
                : a.path.compareTo(b.path),
          );
    for (final f in files.take(repoGraphFilesPerArea)) {
      final id = '$repoGraphFile${f.path}';
      fileNodes.add(f.path);
      nodes[id] = GraphNode(
        path: id,
        title: f.path.split('/').last,
        noteKind: f.lang,
      );
      edges.add(GraphEdge(from: id, to: areaId, kind: GraphEdgeKind.partOf));
    }
  }
  for (final f in map.files) {
    if (!fileNodes.contains(f.path)) continue;
    for (final target in f.imports) {
      if (fileNodes.contains(target)) {
        edges.add(
          GraphEdge(
            from: '$repoGraphFile${f.path}',
            to: '$repoGraphFile$target',
          ),
        );
      }
    }
  }
  // Files the opening note names are always drawn, inside their area.
  final byPath = {for (final f in map.files) f.path: f};
  if (namedBy != null && named.isNotEmpty) {
    nodes[namedBy.path] = GraphNode(
      path: namedBy.path,
      title: namedBy.title,
      noteKind: namedBy.kind,
    );
    for (final path in named.toSet()) {
      final f = byPath[path];
      if (f == null) continue;
      final id = '$repoGraphFile$path';
      if (!nodes.containsKey(id)) {
        nodes[id] = GraphNode(
          path: id,
          title: path.split('/').last,
          noteKind: f.lang,
        );
        final area = areaById[f.area];
        if (area != null) {
          edges.add(
            GraphEdge(
              from: id,
              to: plan.nodeOf(area, expanded),
              kind: GraphEdgeKind.partOf,
            ),
          );
        }
      }
      edges.add(GraphEdge(from: namedBy.path, to: id));
    }
  }
  // The repository hub: top nodes are part of it, notes about it link to it.
  final hub = '$repoGraphRepo${map.repo}';
  nodes[hub] = GraphNode(
    path: hub,
    title: map.repo,
    kind: GraphNodeKind.work,
    count: map.files.length,
  );
  final imported = {
    for (final e in edges)
      if (e.kind == GraphEdgeKind.link) e.to,
  };
  for (final node in [...nodes.values]) {
    final top =
        node.path.startsWith(repoGraphGroup) ||
        (node.path.startsWith(repoGraphArea) && !imported.contains(node.path));
    if (top) {
      edges.add(
        GraphEdge(from: node.path, to: hub, kind: GraphEdgeKind.partOf),
      );
    }
  }
  for (final note in notes) {
    nodes.putIfAbsent(
      note.path,
      () => GraphNode(path: note.path, title: note.title, noteKind: note.kind),
    );
    edges.add(GraphEdge(from: note.path, to: hub));
  }
  return NoteGraph(nodes: nodes.values.toList(), edges: edges);
}

/// One box of the layers diagram: an area or a folded group.
class RepoLayerBox {
  const RepoLayerBox(this.id, this.title, this.files, this.rect);
  final String id;
  final String title;
  final int files;

  /// Left, top, width, height.
  final (double, double, double, double) rect;
}

/// The areas as a layered architecture drawing, with the diagram engine's
/// layered layout: an area sits above the areas it imports, so entry points
/// are on top and the foundations at the bottom. Folded groups as in
/// [planRepoGraph]; areas that import nothing and are imported by nothing
/// go in a grid underneath.
class RepoLayers {
  RepoLayers(this.boxes, this.edges, this.width, this.height);
  final List<RepoLayerBox> boxes;
  final List<(String, String, int)> edges;
  final double width;
  final double height;

  static const boxWidth = 150.0;
  static const boxHeight = 44.0;
}

RepoLayers repoLayers(RepoMap map) {
  final graph = repoMapGraph(map, const {});
  final boxes = [
    for (final n in graph.nodes)
      if (n.path.startsWith(repoGraphArea) || n.path.startsWith(repoGraphGroup))
        n,
  ];
  final ids = [for (final n in boxes) n.path];
  final idSet = ids.toSet();
  final edges = [
    for (final e in graph.edges)
      if (idSet.contains(e.from) && idSet.contains(e.to))
        (e.from, e.to, e.weight),
  ];
  final positions = layoutLayers(
    ids,
    [for (final e in edges) (e.$1, e.$2)],
    {for (final id in ids) id: (RepoLayers.boxWidth, RepoLayers.boxHeight)},
    gapX: 24,
    gapY: 48,
    maxPerLayer: 6,
  );
  var minX = double.infinity, minY = double.infinity;
  for (final p in positions.values) {
    minX = math.min(minX, p.x);
    minY = math.min(minY, p.y);
  }
  if (positions.isEmpty) minX = minY = 0;
  var width = 0.0, height = 0.0;
  final result = <RepoLayerBox>[];
  for (final n in boxes) {
    final p = positions[n.path];
    if (p == null) continue;
    final x = p.x - minX + 8, y = p.y - minY + 8;
    width = math.max(width, x + RepoLayers.boxWidth + 8);
    height = math.max(height, y + RepoLayers.boxHeight + 8);
    result.add(
      RepoLayerBox(n.path, n.title, n.count, (
        x,
        y,
        RepoLayers.boxWidth,
        RepoLayers.boxHeight,
      )),
    );
  }
  return RepoLayers(result, edges, width, height);
}
