import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'widgets/constants.dart';
import 'package:flutter/semantics.dart';
import 'package:anthorum_core/graph.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show KnowledgeStatus, layoutTreeIds;

import 'atlas.dart';
import 'widgets/graph_label.dart';
import 'widgets/banner.dart';
import 'widgets/app_icons.dart';
import 'widgets/ds/app_empty_state.dart';
import 'widgets/loading.dart';

export 'widgets/proposed_entities.dart'
    show ProposedEntityCard, ProposedEntitySheet;

export 'package:anthorum_core/graph.dart'
    show
        GraphEdge,
        GraphEdgeKind,
        GraphNode,
        GraphNodeKind,
        GraphStats,
        CommunityMap,
        NoteGraph,
        buildConceptMap,
        buildLocalNoteGraph,
        buildNoteGraph,
        buildTimelineGraph,
        computeCommunities,
        computeGraphStats,
        restrictNoteGraph,
        kConceptMapMinNotes,
        kConceptMinNotes;

export 'package:anthorum_core/anthorum_core.dart' show KnowledgeStatus;

/// Above this many nodes, a whole-vault graph reliably turns into an
/// unreadable "hairball" (community consensus from PKM tools like Obsidian).
const _hairballThreshold = 180;

/// Connected nodes laid out on the UI thread; more go to an isolate.
const _inlineLayoutNodes = 100;

/// Keeps the interactive graph bounded before layout work runs. High-degree
/// nodes win, with the current note always retained when present; path order
/// makes ties deterministic across rebuilds.
NoteGraph boundGraphForLayout(
  NoteGraph graph, {
  String? currentPath,
  int maxNodes = 200,
  int maxEdges = 500,
}) {
  if (maxNodes < 1 || maxEdges < 0) {
    throw ArgumentError('graph bounds must be non-negative');
  }
  if (graph.nodes.length <= maxNodes && graph.edges.length <= maxEdges) {
    return graph;
  }
  final degree = <String, int>{};
  for (final edge in graph.edges) {
    degree[edge.from] = (degree[edge.from] ?? 0) + 1;
    degree[edge.to] = (degree[edge.to] ?? 0) + 1;
  }
  final nodes = [...graph.nodes]
    ..sort((a, b) {
      final aCurrent = a.path == currentPath ? 1 : 0;
      final bCurrent = b.path == currentPath ? 1 : 0;
      final priority = bCurrent.compareTo(aCurrent);
      if (priority != 0) return priority;
      final degreeOrder = (degree[b.path] ?? 0).compareTo(degree[a.path] ?? 0);
      return degreeOrder == 0 ? a.path.compareTo(b.path) : degreeOrder;
    });
  final kept = nodes.take(maxNodes).map((node) => node.path).toSet();
  final boundedNodes = [
    for (final node in graph.nodes)
      if (kept.contains(node.path)) node,
  ];
  final boundedEdges =
      [
        for (final edge in graph.edges)
          if (kept.contains(edge.from) && kept.contains(edge.to)) edge,
      ]..sort((a, b) {
        final from = a.from.compareTo(b.from);
        if (from != 0) return from;
        final to = a.to.compareTo(b.to);
        if (to != 0) return to;
        return a.kind.index.compareTo(b.kind.index);
      });
  return NoteGraph(
    nodes: boundedNodes,
    edges: boundedEdges.take(maxEdges).toList(growable: false),
  );
}

/// A stable, evenly-spread hue for community [slot] of [total]. Saturation/
/// value are tuned per theme so tints stay legible on light and dark. Shared
/// by the force-directed graph and the Voronoi treemap so a community keeps
/// its color across visualizations.
/// A negative [slot] (no community) is grey.
Color colorForSlot(int slot, int total, ColorScheme scheme) {
  final hue = (slot * 360.0 / math.max(1, total)) % 360;
  final dark = scheme.brightness == Brightness.dark;
  return HSVColor.fromAHSV(
    1,
    hue,
    slot < 0 ? 0 : (dark ? 0.42 : 0.40),
    dark ? 0.55 : 0.82,
  ).toColor();
}

class GraphView extends StatefulWidget {
  const GraphView({
    super.key,
    required this.graph,
    required this.currentPath,
    required this.onOpenPath,
    this.atlas = const AtlasState(),
    this.onAtlasChanged,
    this.totalNodes,
    this.communities,
    this.clusterNames = const {},
    this.onExportSvg,
    this.onAcceptSuggestion,
    this.onRejectSuggestion,
    this.initialSelectedPath,
    this.onSelectionChanged,
    this.onProposedTap,
    this.nodeColors = const {},
  });

  /// Node path -> its own fill, for a graph where colour has a meaning of its
  /// own (what is highlighted in a tree of sizes). The others keep the lens.
  final Map<String, Color> nodeColors;

  final NoteGraph graph;
  final String? currentPath;
  final ValueChanged<String> onOpenPath;

  /// Map, lens and filters; the shell owns it and applies the node filters
  /// before [graph] is built. Here: lens, hidden edge kinds, banner.
  final AtlasState atlas;
  final ValueChanged<AtlasState>? onAtlasChanged;

  /// Nodes before the layout cap; more than `graph.nodes.length` when the cap
  /// cut the graph.
  final int? totalNodes;

  /// The drawn graph (hidden edge kinds removed) and its on-screen layout.
  final Future<void> Function(NoteGraph graph, Map<String, Offset> positions)?
  onExportSvg;
  final Future<void> Function(String from, String to)? onAcceptSuggestion;
  final Future<void> Function(String from, String to)? onRejectSuggestion;
  final String? initialSelectedPath;
  final ValueChanged<String?>? onSelectionChanged;
  final ValueChanged<String>? onProposedTap;

  /// Community assignment (from [computeCommunities]): node colours under the
  /// Topic lens on every map; on Network also clustered layout and zones.
  final CommunityMap? communities;

  /// Cluster label -> the user's name for it.
  final Map<String, String> clusterNames;

  @override
  State<GraphView> createState() => _GraphViewState();
}

class _GraphViewState extends State<GraphView>
    with SingleTickerProviderStateMixin {
  final _transform = TransformationController();
  String? _selectedPath;
  Size? _lastViewport;
  Size? _lastCanvas;

  // LOD (semantic zoom): community aggregates for the collapsed view, cached
  // alongside `_positions`; and whether the view is currently collapsed (below
  // [kLodZoomThreshold]) so chrome and tap semantics can react.
  List<ClusterAgg>? _clusters;
  bool _collapsed = false;

  // Animated zoom-to-cluster (tap a zone → it fills the view and expands).
  late final AnimationController _zoomCtl;
  Animation<Matrix4>? _zoomAnim;
  bool _bannerDismissed = false;

  Set<GraphEdgeKind> get _visibleKinds =>
      GraphEdgeKind.values.toSet().difference(widget.atlas.hiddenEdges);

  /// Zones and clustered layout belong to Network only: elsewhere the
  /// nodes-to-zones flip on pinch read as "strange zooming".
  CommunityMap? get _zoneCommunities =>
      widget.atlas.map == 'allFiles' ? widget.communities : null;

  // Cached force-directed layout — recomputed only when the node set changes,
  // so a tap/chip toggle never re-simulates (and never jitters).
  Map<String, Offset>? _positions;
  Size? _positionsCanvas;
  bool _laying = false;
  int _layoutToken = 0;

  /// Set by filter changes: relayout without jumping the camera.
  bool _keepView = false;

  /// [_positions] belong to the previous graph; a new layout is due.
  bool _stale = false;

  /// [keepOld]: the same map, filtered. Old positions stay drawn until the
  /// new ones land; nodes they lack are simply not drawn meanwhile.
  void _invalidateLayout({bool keepOld = false}) {
    _keepView = keepOld;
    _stale = keepOld;
    if (!keepOld) {
      _positions = null;
      _positionsCanvas = null;
      _clusters = null;
      _lastCanvas = null;
    }
    _laying = false;
    _layoutToken++;
  }

  /// Recomputes the collapsed-view aggregates for the current positions (null
  /// when there is no community assignment or it's a timeline graph).
  GraphLayout get _layout => layoutOf(widget.atlas.map);

  void _refreshClusters(NoteGraph graph) {
    final communities = _zoneCommunities;
    final positions = _positions;
    _clusters =
        (communities == null ||
            positions == null ||
            _layout != GraphLayout.force)
        ? null
        : clusterAggregates(graph, positions, communities);
  }

  /// Computes positions once per node-set: inline for small graphs, in an
  /// isolate for large ones. While a filter relayout runs, the old positions
  /// stay on screen ([_stale]) instead of a spinner.
  void _ensureLayout(NoteGraph graph, Size viewport) {
    if ((_positions != null && !_stale) || _laying) return;
    final canvas = graphCanvasSize(
      graph,
      widget.currentPath,
      viewport,
      layout: _layout,
    );
    final instant = instantPositions(_layout, graph, canvas);
    if (instant != null) {
      _stale = false;
      _positions = instant;
      _positionsCanvas = canvas;
      return;
    }
    final plan = planGraphLayout(graph, canvas, communities: _zoneCommunities);
    void land(Map<String, Offset> pos) {
      _stale = false;
      _positions = pos;
      _positionsCanvas = boundsCanvas(pos);
      _refreshClusters(graph);
    }

    // Inline is instant (no spinner); above this the simulation would drop
    // frames, so it moves to an isolate.
    if (plan.connectedCount <= _inlineLayoutNodes) {
      land(plan.positions(runForceLayout(plan.request)));
      return;
    }
    _laying = true;
    final token = _layoutToken;
    compute(runForceLayout, plan.request).then((flat) {
      if (!mounted || token != _layoutToken) return;
      setState(() {
        _laying = false;
        land(plan.positions(flat));
      });
    });
  }

  @override
  void initState() {
    super.initState();
    _selectedPath = widget.initialSelectedPath ?? widget.currentPath;
    _transform.addListener(_onTransform);
    _zoomCtl = AnimationController(vsync: this, duration: kMotionGraphZoom)
      ..addListener(() {
        if (_zoomAnim case final anim?) _transform.value = anim.value;
      });
  }

  /// Repaints happen per-frame via the painter's `repaint:` listenable; here we
  /// only flip the collapsed bucket (cheap, on threshold-cross) so chrome and
  /// tap semantics track the zoom.
  void _onTransform() {
    final scale = _transform.value.getMaxScaleOnAxis();
    final collapsed =
        _zoneCommunities != null &&
        (_clusters?.length ?? 0) >= 2 &&
        scale < kLodZoomThreshold;
    if (collapsed != _collapsed) setState(() => _collapsed = collapsed);
  }

  @override
  void didUpdateWidget(covariant GraphView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSelectedPath != widget.initialSelectedPath &&
        widget.initialSelectedPath != null) {
      _selectedPath = widget.initialSelectedPath;
    } else if (oldWidget.currentPath != widget.currentPath &&
        widget.initialSelectedPath == null) {
      _selectedPath = widget.currentPath;
      _invalidateLayout();
    } else if (!_sameNodes(oldWidget.graph.nodes, widget.graph.nodes)) {
      _selectedPath =
          widget.graph.nodes.any((node) => node.path == _selectedPath)
          ? _selectedPath
          : widget.currentPath;
      // Same map, filtered: keep the camera and the old picture until the
      // new layout lands.
      _invalidateLayout(
        keepOld: oldWidget.atlas.map == widget.atlas.map && _positions != null,
      );
    } else if (oldWidget.atlas.map != widget.atlas.map) {
      _invalidateLayout();
    }
  }

  @override
  void dispose() {
    _zoomCtl.dispose();
    _transform.removeListener(_onTransform);
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.graph.nodes.isEmpty) {
      return widget.atlas.map == 'timeline'
          ? const AppEmptyState(
              icon: AppIcons.graph,
              title: 'Nothing read yet',
              hint: 'Articles you open or finish appear here, day by day.',
            )
          : const AppEmptyState(
              icon: AppIcons.graph,
              title: 'Graph is empty',
              hint: 'Link notes to each other and they appear here.',
            );
    }
    final displayGraph = widget.graph;
    final selected = displayGraph.nodes
        .where((node) => node.path == _selectedPath)
        .firstOrNull;
    final scheme = Theme.of(context).colorScheme;
    final shown = widget.graph.nodes.length;
    final total = math.max(shown, widget.totalNodes ?? shown);
    final showHairballBanner =
        widget.atlas.map == 'allFiles' &&
        total > _hairballThreshold &&
        !_bannerDismissed;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: kSpace12,
            vertical: 6,
          ),
          child: Wrap(
            spacing: kSpace12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              GraphLegend(
                visibleKinds: _visibleKinds,
                presentKinds: {for (final e in displayGraph.edges) e.kind},
                onToggle: (kind) => widget.onAtlasChanged?.call(
                  widget.atlas.copyWith(
                    hiddenEdges: toggled(widget.atlas.hiddenEdges, kind),
                  ),
                ),
              ),
              if (widget.onExportSvg != null)
                IconButton(
                  tooltip: 'Export SVG',
                  icon: const Icon(Icons.ios_share),
                  // Positions land during layout, after this row builds:
                  // read them on tap.
                  onPressed: () {
                    final positions = _positions;
                    if (positions == null) return;
                    widget.onExportSvg!(
                      NoteGraph(
                        nodes: displayGraph.nodes,
                        edges: [
                          for (final e in displayGraph.edges)
                            if (_visibleKinds.contains(e.kind)) e,
                        ],
                      ),
                      positions,
                    );
                  },
                ),
            ],
          ),
        ),
        if (widget.atlas.map == 'structure')
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: kSpace12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '${displayGraph.nodes.length} ${displayGraph.nodes.length == 1 ? 'note' : 'notes'} in part-of relations',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ),
        // The advisory banner and the selected-node bar float over the
        // canvas: appearing in the Column reflowed (and re-laid-out) the
        // whole graph on every node tap or dismiss.
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(child: _canvas(scheme, displayGraph)),
              if (showHairballBanner)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: appBanner(
                    backgroundColor: null,
                    elevation: kElevation2,
                    content: Text(
                      total > shown
                          ? 'Showing the $shown best-linked of $total notes. '
                                'Filters or Neighbourhood show the rest.'
                          : '$shown notes in view — this can get hard to read.',
                    ),
                    actions: [
                      if (widget.onAtlasChanged != null)
                        TextButton(
                          onPressed: () => widget.onAtlasChanged!(
                            widget.atlas.copyWith(map: 'local'),
                          ),
                          child: const Text('Neighbourhood'),
                        ),
                      TextButton(
                        onPressed: () =>
                            setState(() => _bannerDismissed = true),
                        child: const Text('Dismiss'),
                      ),
                    ],
                  ),
                ),
              if (selected != null) ...[
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Builder(
                    builder: (context) {
                      final root = widget.currentPath;
                      final proposed =
                          root != null &&
                          displayGraph.edges.any(
                            (edge) =>
                                edge.status == KnowledgeStatus.proposed &&
                                ((edge.from == root &&
                                        edge.to == selected.path) ||
                                    (edge.to == root &&
                                        edge.from == selected.path)),
                          );
                      final from = root;
                      final to = selected.path;
                      return Material(
                        color: scheme.surfaceContainerLow,
                        elevation: kElevation2,
                        child: ListTile(
                          dense: true,
                          leading: const Icon(Icons.description_outlined),
                          title: Text(selected.title, maxLines: 1),
                          subtitle: switch (connectionReason(
                            displayGraph,
                            widget.currentPath,
                            selected.path,
                          )) {
                            final r? => Text(
                              r,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            _ => null,
                          },
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (proposed &&
                                  from != null &&
                                  widget.onAcceptSuggestion != null)
                                Tooltip(
                                  message: 'Accept suggested link',
                                  child: TextButton.icon(
                                    onPressed: () =>
                                        widget.onAcceptSuggestion!(from, to),
                                    icon: const Icon(Icons.check),
                                    label: const Text('Accept'),
                                  ),
                                ),
                              if (proposed &&
                                  from != null &&
                                  widget.onRejectSuggestion != null)
                                Tooltip(
                                  message: 'Reject suggested link',
                                  child: TextButton.icon(
                                    onPressed: () =>
                                        widget.onRejectSuggestion!(from, to),
                                    icon: const Icon(AppIcons.close),
                                    label: const Text('Reject'),
                                  ),
                                ),
                              FilledButton.tonalIcon(
                                key: const Key('graph-open'),
                                onPressed: () {
                                  if (selected.noteKind == 'proposed' &&
                                      widget.onProposedTap != null) {
                                    widget.onProposedTap!(selected.path);
                                  } else {
                                    widget.onOpenPath(selected.path);
                                  }
                                },
                                icon: const Icon(Icons.open_in_new),
                                label: const Text('Open'),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _canvas(ColorScheme scheme, NoteGraph displayGraph) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        _ensureLayout(displayGraph, viewport);
        final positions = _positions;
        final canvas = _positionsCanvas;
        if (positions == null || canvas == null) {
          return const Center(child: LoadingIndicator());
        }
        _fitWhenLayoutChanges(viewport, canvas);
        return Stack(
          children: [
            InteractiveViewer(
              transformationController: _transform,
              constrained: false,
              minScale: 0.3,
              maxScale: 3,
              boundaryMargin: const EdgeInsets.all(80),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) =>
                    _onCanvasTap(details.localPosition, viewport),
                child: CustomPaint(
                  size: canvas,
                  painter: GraphPainter(
                    graph: displayGraph,
                    positions: positions,
                    selectedPath: _selectedPath,
                    colorScheme: scheme,
                    labelStyle: Theme.of(context).textTheme.labelSmall!,
                    visibleEdgeKinds: _visibleKinds,
                    onSelect: _setSelectedPath,
                    communities: widget.communities,
                    lens: widget.atlas.lens,
                    layout: _layout,
                    query: widget.atlas.query,
                    clusterNames: widget.clusterNames,
                    clusters: _zoneCommunities == null ? null : _clusters,
                    viewport: viewport,
                    transform: _transform,
                    nodeColors: widget.nodeColors,
                  ),
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton.filledTonal(
                key: const Key('graph-fit'),
                tooltip: 'Fit graph',
                onPressed: () => _fit(viewport, canvas, animate: true),
                icon: const Icon(Icons.fit_screen),
              ),
            ),
          ],
        );
      },
    );
  }

  void _setSelectedPath(String? path) {
    if (path != null &&
        widget.onProposedTap != null &&
        widget.graph.nodes.any(
          (node) => node.path == path && node.noteKind == 'proposed',
        )) {
      widget.onProposedTap!(path);
      return;
    }
    if (_selectedPath == path) return;
    setState(() => _selectedPath = path);
    widget.onSelectionChanged?.call(path);
  }

  void _fitWhenLayoutChanges(Size viewport, Size canvas) {
    if (_lastViewport == viewport && _lastCanvas == canvas) return;
    final keep = _keepView && _lastViewport == viewport;
    final first = _lastViewport == null;
    _lastViewport = viewport;
    _lastCanvas = canvas;
    _keepView = false;
    if (keep) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _fit(viewport, canvas, animate: !first);
    });
  }

  void _fit(Size viewport, Size canvas, {bool animate = false}) {
    void apply(Matrix4 end) =>
        animate ? _animateTo(end) : _transform.value = end;
    if ((_layout == GraphLayout.timeline || _layout == GraphLayout.tree) &&
        canvas.height > canvas.width) {
      // Vertical timeline or outline: fit the width, start at the top, the
      // first line below the fit button.
      final scale = math.min(1.0, viewport.width / canvas.width);
      apply(
        Matrix4.identity()
          ..translateByDouble(
            (viewport.width - canvas.width * scale) / 2,
            kMinTapTarget,
            0,
            1,
          )
          ..scaleByDouble(scale, scale, scale, 1),
      );
      return;
    }
    // Frame the nodes, not the whole canvas: a 3-node focused graph would
    // otherwise sit as specks across an empty screen.
    final points = _positions?.values;
    final box = points == null || points.isEmpty
        ? Offset.zero & canvas
        : Rect.fromPoints(
            Offset(
              points.map((p) => p.dx).reduce(math.min),
              points.map((p) => p.dy).reduce(math.min),
            ),
            Offset(
              points.map((p) => p.dx).reduce(math.max),
              points.map((p) => p.dy).reduce(math.max),
            ),
          ).inflate(80);
    final scale = math.min(
      2.0,
      math.min(viewport.width / box.width, viewport.height / box.height),
    );
    apply(
      Matrix4.identity()
        ..translateByDouble(
          viewport.width / 2 - box.center.dx * scale,
          viewport.height / 2 - box.center.dy * scale,
          0,
          1,
        )
        ..scaleByDouble(scale, scale, scale, 1),
    );
  }

  /// Tap routing: while collapsed, a tap on a cluster zone zooms into it (so it
  /// expands into circles); otherwise it selects the node under the point.
  void _onCanvasTap(Offset point, Size viewport) {
    final positions = _positions;
    if (positions == null) return;
    final clusters = _clusters;
    if (_collapsed &&
        clusters != null &&
        !widget.graph.nodes.any((node) => node.noteKind == 'proposed')) {
      // Nearest zone whose radius contains the tap (canvas coords).
      ClusterAgg? hit;
      var best = double.infinity;
      for (final agg in clusters) {
        final d = (agg.core - point).distance;
        if (d <= agg.radius && d < best) {
          best = d;
          hit = agg;
        }
      }
      if (hit != null) {
        _zoomToRect(
          viewport,
          Rect.fromCircle(center: hit.core, radius: hit.radius),
        );
        return;
      }
    }
    final node = hitGraphNode(widget.graph, positions, point);
    if (node != null) _setSelectedPath(node);
  }

  /// Animates the view to frame [target] (canvas coords), zooming in past
  /// [kLodZoomThreshold] so a tapped zone expands into its individual circles.
  void _zoomToRect(Size viewport, Rect target) {
    final fit = math.min(
      viewport.width / target.width,
      viewport.height / target.height,
    );
    // Clamp into [threshold+ε, maxScale] so the zone always expands but never
    // over-zooms past the InteractiveViewer's max.
    final scale = fit.clamp(kLodZoomThreshold + 0.1, 3.0);
    final end = Matrix4.identity()
      ..translateByDouble(
        viewport.width / 2 - target.center.dx * scale,
        viewport.height / 2 - target.center.dy * scale,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, scale, 1);
    _animateTo(end);
  }

  void _animateTo(Matrix4 end) {
    _zoomAnim = Matrix4Tween(
      begin: _transform.value.clone(),
      end: end,
    ).animate(CurvedAnimation(parent: _zoomCtl, curve: kEasingStandard));
    _zoomCtl.forward(from: 0);
  }

  bool _sameNodes(List<GraphNode> a, List<GraphNode> b) =>
      a.length == b.length &&
      List.generate(a.length, (i) => a[i].path == b[i].path).every((v) => v);
}

/// Positions for a graph via a force-directed layout, keyed by node path.
/// `focalPath` is accepted for API stability but the layout self-centres.
/// True when the graph is a Timeline projection (contains day nodes), which
/// uses a chronological layout instead of the force-directed one.
bool isTimelineGraph(NoteGraph graph) =>
    graph.nodes.any((n) => n.kind == GraphNodeKind.day);

GraphLayout _sniffLayout(NoteGraph graph) =>
    isTimelineGraph(graph) ? GraphLayout.timeline : GraphLayout.force;

/// Positions for layouts that do not need force simulation; null for force.
Map<String, Offset>? instantPositions(
  GraphLayout layout,
  NoteGraph graph,
  Size canvas,
) {
  switch (layout) {
    case GraphLayout.force:
      return null;
    case GraphLayout.timeline:
      return timelinePositions(graph, canvas);
    case GraphLayout.tree:
      const top = '\u0000roots'; // synthetic root: no node has this id
      final children = <String, List<String>>{};
      final hasParent = <String>{};
      for (final e in graph.edges) {
        if (e.kind != GraphEdgeKind.partOf) continue;
        (children[e.to] ??= []).add(e.from);
        hasParent.add(e.from);
      }
      final roots = [
        for (final n in graph.nodes)
          if (!hasParent.contains(n.path)) n.path,
      ];
      // Portrait (phone): an outline, one note per line, so titles fit.
      if (canvas.height > canvas.width) {
        return _treeColumn(graph, children, roots);
      }
      // Nodes only reachable through a part-of cycle get a root of their own.
      var placed = layoutTreeIds(top, {...children, top: roots}).positions;
      for (final n in graph.nodes) {
        if (placed.containsKey(n.path)) continue;
        roots.add(n.path);
        placed = layoutTreeIds(top, {...children, top: roots}).positions;
      }
      return {
        for (final n in graph.nodes)
          if (placed[n.path] case final p?) n.path: Offset(p.x, p.y - 180),
      };
  }
}

const _kTreeIndent = 28.0;

/// Outline of the part-of forest: parents above their children, each note on
/// its own line, indented by depth. Nodes only on a cycle start a root each.
Map<String, Offset> _treeColumn(
  NoteGraph graph,
  Map<String, List<String>> children,
  List<String> roots,
) {
  final out = <String, Offset>{};
  void visit(String id, int depth) {
    if (out.containsKey(id)) return;
    out[id] = Offset(
      32 + depth * _kTreeIndent,
      32 + out.length * _kTimelineLine,
    );
    for (final child in children[id] ?? const <String>[]) {
      visit(child, depth + 1);
    }
  }

  for (final root in roots) {
    visit(root, 0);
  }
  for (final n in graph.nodes) {
    visit(n.path, 0);
  }
  return out;
}

/// Chronological layout: day nodes on the x-axis by date, articles pulled toward
/// the day(s) they connect to and staggered vertically to reduce overlap. O(n),
/// deterministic — no physics needed for a timeline.
Map<String, Offset> timelinePositions(NoteGraph graph, Size size) {
  // Portrait (phone): days top to bottom, each note on its own line beside
  // its newest day, so titles fit.
  if (size.height > size.width) return _timelineColumn(graph);
  return _timelineRow(graph, size);
}

const _kTimelineLine = 36.0;
const _kTimelineDayGap = 48.0;

/// Canvas height [_timelineColumn] needs.
double timelineColumnHeight(NoteGraph graph) {
  final days = graph.nodes.where((n) => n.kind == GraphNodeKind.day).length;
  final notes = graph.nodes.length - days;
  return 80 + notes * _kTimelineLine + days * _kTimelineDayGap;
}

Map<String, Offset> _timelineColumn(NoteGraph graph) {
  // Newest day first, like the Journal.
  final days = graph.nodes.where((n) => n.kind == GraphNodeKind.day).toList()
    ..sort((a, b) => b.title.compareTo(a.title));
  final newestDay = <String, String>{};
  for (final e in graph.edges) {
    if (!e.from.startsWith('day:')) continue;
    final current = newestDay[e.to];
    if (current == null || e.from.compareTo(current) > 0) {
      newestDay[e.to] = e.from;
    }
  }
  final notesByDay = <String, List<String>>{};
  for (final node in graph.nodes) {
    if (node.kind == GraphNodeKind.day) continue;
    final day = newestDay[node.path];
    if (day != null) notesByDay.putIfAbsent(day, () => []).add(node.path);
  }
  const dayX = 48.0;
  const noteX = 110.0;
  final pos = <String, Offset>{};
  var y = 40.0;
  for (final day in days) {
    pos[day.path] = Offset(dayX, y);
    final notes = notesByDay[day.path] ?? const <String>[];
    for (var i = 0; i < notes.length; i++) {
      pos[notes[i]] = Offset(noteX, y + i * _kTimelineLine);
    }
    y += math.max(1, notes.length) * _kTimelineLine + _kTimelineDayGap;
  }
  for (final node in graph.nodes) {
    pos.putIfAbsent(node.path, () => Offset(noteX, y));
  }
  return pos;
}

Map<String, Offset> _timelineRow(NoteGraph graph, Size size) {
  final w = size.width.isFinite && size.width > 0 ? size.width : 1000.0;
  final h = size.height.isFinite && size.height > 0 ? size.height : 1000.0;
  const margin = 90.0;
  final innerW = math.max(1.0, w - 2 * margin);
  final days = graph.nodes.where((n) => n.kind == GraphNodeKind.day).toList()
    ..sort((a, b) => a.title.compareTo(b.title));
  final dayX = <String, double>{};
  for (var i = 0; i < days.length; i++) {
    dayX[days[i].path] = days.length == 1
        ? w / 2
        : margin + innerW * i / (days.length - 1);
  }
  final neighbourDayX = <String, List<double>>{};
  for (final e in graph.edges) {
    if (dayX[e.from] case final x?) {
      neighbourDayX.putIfAbsent(e.to, () => []).add(x);
    }
    if (dayX[e.to] case final x?) {
      neighbourDayX.putIfAbsent(e.from, () => []).add(x);
    }
  }
  final pos = <String, Offset>{
    for (final day in days) day.path: Offset(dayX[day.path]!, h / 2),
  };
  final laneCount = <int, int>{}; // per x-bucket, for vertical stagger
  for (final node in graph.nodes) {
    if (node.kind == GraphNodeKind.day) continue;
    final xs = neighbourDayX[node.path];
    final x = (xs == null || xs.isEmpty)
        ? w / 2
        : xs.reduce((a, b) => a + b) / xs.length;
    final bucket = (x / 44).round();
    final used = laneCount[bucket] ?? 0;
    laneCount[bucket] = used + 1;
    final ring = (used ~/ 2) + 1;
    final y = h / 2 + (used.isEven ? 1 : -1) * ring * 48.0;
    pos[node.path] = Offset(x, y.clamp(24.0, h - 24));
  }
  return pos;
}

/// The node under [point]: the nearest one whose own circle (plus an 8 px
/// touch margin) contains it, so a small note next to a hub can be tapped.
String? hitGraphNode(
  NoteGraph graph,
  Map<String, Offset> positions,
  Offset point,
) {
  String? best;
  var bestDistance = double.infinity;
  for (final node in graph.nodes) {
    final center = positions[node.path];
    if (center == null) continue;
    final distance = (center - point).distance;
    if (distance <= GraphPainter._radiusFor(node) + 8 &&
        distance < bestDistance) {
      best = node.path;
      bestDistance = distance;
    }
  }
  return best;
}

/// The community label a graph node belongs to, or null if unassigned: note
/// nodes resolve by path, concept hubs by their tag (the node title).
String? clusterLabelOf(GraphNode node, CommunityMap communities) {
  switch (node.kind) {
    case GraphNodeKind.concept:
      return communities.tagToCluster[node.title];
    case GraphNodeKind.note:
      return communities.noteToCluster[node.path];
    case GraphNodeKind.work:
    case GraphNodeKind.day:
      return null;
  }
}

/// A per-node cluster index (into [CommunityMap.clusterOrder]) aligned to
/// [nodes]; -1 for unassigned nodes. Isolate-safe primitive for the layout.
Int32List clusterIdsForNodes(List<GraphNode> nodes, CommunityMap communities) {
  final slot = {
    for (var i = 0; i < communities.clusterOrder.length; i++)
      communities.clusterOrder[i]: i,
  };
  final out = Int32List(nodes.length);
  for (var i = 0; i < nodes.length; i++) {
    final label = clusterLabelOf(nodes[i], communities);
    out[i] = label == null ? -1 : (slot[label] ?? -1);
  }
  return out;
}

/// Below this zoom scale the graph collapses each community into a single
/// "zone + core" glyph; at or above it, individual nodes render.
/// ponytail: tuned so the default `_fit` (whole-graph) view starts collapsed.
const kLodZoomThreshold = 0.6;

/// On-screen px for zone labels; divided by the live zoom so they stay a
/// constant readable size however far the view is zoomed out.
const kZoneLabelPx = 13.0;

/// A community collapsed to one glyph for the zoomed-out (LOD) view.
@immutable
class ClusterAgg {
  const ClusterAgg({
    required this.label,
    required this.colorSlot,
    required this.core,
    required this.radius,
    required this.count,
  });

  final String label; // community name (its dominant tag)
  final int colorSlot; // index into CommunityMap.clusterOrder → color hue
  final Offset core; // centroid of member positions
  final double radius; // encloses the members → the zone size
  final int count; // member node count
}

/// One [ClusterAgg] per community that has positioned members — a couple of
/// cheap passes over the nodes. Feeds the collapsed LOD render + its tap targets.
List<ClusterAgg> clusterAggregates(
  NoteGraph graph,
  Map<String, Offset> positions,
  CommunityMap communities,
) {
  final slot = {
    for (var i = 0; i < communities.clusterOrder.length; i++)
      communities.clusterOrder[i]: i,
  };
  final members = <String, List<Offset>>{};
  for (final node in graph.nodes) {
    final label = clusterLabelOf(node, communities);
    if (label == null) continue;
    if (positions[node.path] case final p?) {
      members.putIfAbsent(label, () => []).add(p);
    }
  }
  final out = <ClusterAgg>[];
  for (final label in communities.clusterOrder) {
    final pts = members[label];
    if (pts == null || pts.isEmpty) continue;
    var cx = 0.0, cy = 0.0;
    for (final p in pts) {
      cx += p.dx;
      cy += p.dy;
    }
    final core = Offset(cx / pts.length, cy / pts.length);
    var maxD = 0.0;
    for (final p in pts) {
      maxD = math.max(maxD, (p - core).distance);
    }
    out.add(
      ClusterAgg(
        label: label,
        colorSlot: slot[label] ?? 0,
        core: core,
        radius: maxD + 28, // pad so the zone encloses the outermost node dot
        count: pts.length,
      ),
    );
  }
  return out;
}

/// One force layout, the same whether it runs inline or in an isolate.
/// Only the *connected* nodes are force-directed (edge-less ones would be
/// flung to the frame border); isolated nodes go in a grid strip at the
/// bottom, so the view reads as a clustered core plus a shelf of loners.
class GraphLayoutPlan {
  GraphLayoutPlan._(
    this.request,
    this._connected,
    this._isolated,
    this._cols,
    this._mainH,
  );

  /// Isolate-sendable; run it with [runForceLayout].
  final LayoutRequest request;
  final List<String> _connected;
  final List<String> _isolated;
  final int _cols;
  final double _mainH;

  int get connectedCount => _connected.length;

  /// Node positions from [runForceLayout]'s output.
  Map<String, Offset> positions(Float64List flat) {
    final pos = <String, Offset>{
      for (var i = 0; i < _connected.length; i++)
        _connected[i]: Offset(flat[2 * i], flat[2 * i + 1]),
    };
    for (var i = 0; i < _isolated.length; i++) {
      final r = i ~/ _cols;
      final c = i % _cols;
      pos[_isolated[i]] = Offset(48 + c * 96, _mainH + 24 + r * 46);
    }
    return normalizePositions(pos);
  }
}

GraphLayoutPlan planGraphLayout(
  NoteGraph graph,
  Size canvas, {
  CommunityMap? communities,
}) {
  final w = canvas.width;
  final h = canvas.height;
  final degree = <String, int>{};
  for (final e in graph.edges) {
    degree[e.from] = (degree[e.from] ?? 0) + 1;
    degree[e.to] = (degree[e.to] ?? 0) + 1;
  }
  final connected = [
    for (final n in graph.nodes)
      if ((degree[n.path] ?? 0) > 0) n,
  ];
  final isolated = [
    for (final n in graph.nodes)
      if ((degree[n.path] ?? 0) == 0) n.path,
  ]..sort();

  final cols = math.max(1, (w / 96).floor());
  final gridRows = isolated.isEmpty ? 0 : (isolated.length / cols).ceil();
  final gridH = gridRows == 0 ? 0.0 : gridRows * 46.0 + 24;
  final mainH = math.max(240.0, h - gridH);

  final index = {
    for (var i = 0; i < connected.length; i++) connected[i].path: i,
  };
  // Edges + parallel weights over the connected set, built in lockstep.
  final edges = <(int, int)>[];
  final weightList = <double>[];
  for (final e in graph.edges) {
    final a = index[e.from];
    final b = index[e.to];
    if (a == null || b == null) continue;
    edges.add((a, b));
    weightList.add(e.weight.toDouble());
  }
  return GraphLayoutPlan._(
    LayoutRequest(
      connected.length,
      edges,
      w,
      mainH,
      iterationsFor(connected.length),
      clusterId: communities == null
          ? null
          : clusterIdsForNodes(connected, communities),
      edgeWeight: communities == null ? null : Float64List.fromList(weightList),
    ),
    [for (final n in connected) n.path],
    isolated,
    cols,
    mainH,
  );
}

Map<String, Offset> forceLayoutPositions(
  NoteGraph graph,
  Size canvas, {
  CommunityMap? communities,
}) {
  final plan = planGraphLayout(graph, canvas, communities: communities);
  return plan.positions(runForceLayout(plan.request));
}

/// Shifts positions so the top-left of the layout sits at a fixed pad — keeps
/// everything positive and lets [boundsCanvas] size the canvas to the content.
Map<String, Offset> normalizePositions(Map<String, Offset> pos) {
  if (pos.isEmpty) return pos;
  var minX = double.infinity, minY = double.infinity;
  for (final o in pos.values) {
    minX = math.min(minX, o.dx);
    minY = math.min(minY, o.dy);
  }
  const pad = 60.0;
  return {
    for (final e in pos.entries)
      e.key: Offset(e.value.dx - minX + pad, e.value.dy - minY + pad),
  };
}

/// A canvas that just encloses normalized [pos] (top-left already padded).
Size boundsCanvas(Map<String, Offset> pos) {
  if (pos.isEmpty) return const Size(1000, 1000);
  var maxX = 0.0, maxY = 0.0;
  for (final o in pos.values) {
    maxX = math.max(maxX, o.dx);
    maxY = math.max(maxY, o.dy);
  }
  return Size(maxX + 60, maxY + 60);
}

/// A square canvas that grows with node count so a force layout has room to
/// spread (no ring radii any more).
Size graphCanvasSize(
  NoteGraph graph,
  String? focalPath,
  Size viewport, {
  GraphLayout? layout,
}) {
  final n = graph.nodes.length;
  if (n == 0) return viewport;
  if (layout == GraphLayout.tree) {
    // Positions do not depend on the canvas; size it to enclose them.
    final bounds = boundsCanvas(instantPositions(layout!, graph, viewport)!);
    return Size(
      math.max(viewport.width, bounds.width),
      math.max(viewport.height, bounds.height),
    );
  }
  if ((layout ?? _sniffLayout(graph)) == GraphLayout.timeline) {
    final days = graph.nodes.where((x) => x.kind == GraphNodeKind.day).length;
    final length = (days * 150 + 200).toDouble();
    if (viewport.height > viewport.width) {
      return Size(
        viewport.width,
        math.max(viewport.height, timelineColumnHeight(graph)),
      );
    }
    return Size(
      math.max(viewport.width, length),
      math.max(viewport.height, 900),
    );
  }
  final dim = math.max(
    math.max(viewport.width, viewport.height),
    math.sqrt(n) * 160,
  );
  return Size.square(dim);
}

/// Fewer iterations for big graphs so `All files` (~1700+) stays affordable.
int iterationsFor(int n) => n > 600 ? 60 : 120;

/// Fruchterman–Reingold layout. Pure + deterministically seeded, so it can run
/// in a background isolate and never jitters between rebuilds. O(n²·iterations);
/// returns a flat `[x0,y0,x1,y1,…]` (isolate-sendable) for `n` nodes in a
/// `width × height` frame. `edges` are index pairs into the node list.
/// ponytail: O(n²) repulsion; fine to ~2k nodes. For 10k, switch to Barnes–Hut.
Float64List forceDirectedFlat(
  int n,
  List<(int, int)> edges,
  double width,
  double height,
  int iterations, {
  Int32List? clusterId,
  Float64List? edgeWeight,
}) {
  final out = Float64List(2 * n);
  if (n == 0) return out;
  if (n == 1) {
    out[0] = width / 2;
    out[1] = height / 2;
    return out;
  }
  final rng = math.Random(42);
  // Ideal spacing; capped so a 3-node graph does not span the whole canvas.
  final k = math.min(140.0, math.sqrt(width * height / n));
  final cx = width / 2;
  final cy = height / 2;
  final px = Float64List(n);
  final py = Float64List(n);

  // Map raw cluster ids (indices into clusterOrder, may be sparse) to dense
  // slots 0..K-1 in first-seen order, and place each slot centroid on a ring so
  // same-cluster nodes seed together instead of on one global index ring.
  final clustered = clusterId != null;
  final slotOf = <int, int>{};
  if (clustered) {
    for (var i = 0; i < n; i++) {
      final c = clusterId[i];
      if (c >= 0) slotOf.putIfAbsent(c, () => slotOf.length);
    }
  }
  final clusterCount = math.max(1, slotOf.length);
  final seedX = Float64List(clusterCount);
  final seedY = Float64List(clusterCount);
  if (clustered) {
    final radius = math.min(width, height) / 3;
    for (var g = 0; g < clusterCount; g++) {
      final a = 2 * math.pi * g / clusterCount;
      seedX[g] = cx + math.cos(a) * radius;
      seedY[g] = cy + math.sin(a) * radius;
    }
  }

  for (var i = 0; i < n; i++) {
    if (clustered && clusterId[i] >= 0) {
      final g = slotOf[clusterId[i]]!;
      px[i] = seedX[g] + (rng.nextDouble() - 0.5) * k;
      py[i] = seedY[g] + (rng.nextDouble() - 0.5) * k;
    } else if (clustered) {
      px[i] = cx + (rng.nextDouble() - 0.5) * width / 3;
      py[i] = cy + (rng.nextDouble() - 0.5) * height / 3;
    } else {
      final a = 2 * math.pi * i / n;
      px[i] = cx + math.cos(a) * width / 3 + rng.nextDouble();
      py[i] = cy + math.sin(a) * height / 3 + rng.nextDouble();
    }
  }
  final dx = Float64List(n);
  final dy = Float64List(n);
  var temp = width / 10;
  for (var iter = 0; iter < iterations; iter++) {
    for (var i = 0; i < n; i++) {
      dx[i] = 0;
      dy[i] = 0;
    }
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        var ddx = px[i] - px[j];
        var ddy = py[i] - py[j];
        var dist = math.sqrt(ddx * ddx + ddy * ddy);
        if (dist < 0.01) {
          ddx = rng.nextDouble() - 0.5;
          ddy = rng.nextDouble() - 0.5;
          dist = 0.01;
        }
        final rep = k * k / dist; // repulsion
        final fx = ddx / dist * rep;
        final fy = ddy / dist * rep;
        dx[i] += fx;
        dy[i] += fy;
        dx[j] -= fx;
        dy[j] -= fy;
      }
    }
    for (var ei = 0; ei < edges.length; ei++) {
      final (a, b) = edges[ei];
      var ddx = px[a] - px[b];
      var ddy = py[a] - py[b];
      var dist = math.sqrt(ddx * ddx + ddy * ddy);
      if (dist < 0.01) dist = 0.01;
      var att = dist * dist / k; // attraction along edges
      // Stronger ties (higher co-occurrence weight) pull their endpoints tighter,
      // which packs dense communities into visible blobs. weight>=1 ⇒ factor>=1.
      if (edgeWeight != null) att *= 1 + math.log(math.max(1, edgeWeight[ei]));
      final fx = ddx / dist * att;
      final fy = ddy / dist * att;
      dx[a] -= fx;
      dy[a] -= fy;
      dx[b] += fx;
      dy[b] += fy;
    }
    if (clustered) {
      // Per-cluster gravity: recompute each cluster's centroid, pull its members
      // toward it so communities contract into separated agglomerations. A weak
      // global pull keeps the whole layout bounded on the canvas.
      final gx = Float64List(clusterCount);
      final gy = Float64List(clusterCount);
      final gc = Int32List(clusterCount);
      for (var i = 0; i < n; i++) {
        final c = clusterId[i];
        if (c < 0) continue;
        final g = slotOf[c]!;
        gx[g] += px[i];
        gy[g] += py[i];
        gc[g]++;
      }
      for (var g = 0; g < clusterCount; g++) {
        if (gc[g] > 0) {
          gx[g] /= gc[g];
          gy[g] /= gc[g];
        }
      }
      const clusterGravity = 0.09;
      const globalGravity = 0.01;
      for (var i = 0; i < n; i++) {
        final c = clusterId[i];
        if (c >= 0) {
          final g = slotOf[c]!;
          dx[i] += (gx[g] - px[i]) * clusterGravity;
          dy[i] += (gy[g] - py[i]) * clusterGravity;
        }
        dx[i] += (cx - px[i]) * globalGravity;
        dy[i] += (cy - py[i]) * globalGravity;
      }
    } else {
      // Gentle centre gravity so edge-less nodes settle in a loose cloud around
      // the connected core instead of being flung to the frame border.
      const gravity = 0.04;
      for (var i = 0; i < n; i++) {
        dx[i] += (cx - px[i]) * gravity;
        dy[i] += (cy - py[i]) * gravity;
      }
    }
    for (var i = 0; i < n; i++) {
      final d = math.sqrt(dx[i] * dx[i] + dy[i] * dy[i]);
      if (d > 0) {
        final lim = math.min(d, temp);
        // No clamp: centre gravity keeps the layout bounded, and the caller
        // fits the canvas to the actual result (so nothing piles on a border).
        px[i] += dx[i] / d * lim;
        py[i] += dy[i] / d * lim;
      }
    }
    temp *= 0.95; // cool
  }
  for (var i = 0; i < n; i++) {
    out[2 * i] = px[i];
    out[2 * i + 1] = py[i];
  }
  return out;
}

/// Isolate-sendable layout request (primitives only).
@immutable
class LayoutRequest {
  const LayoutRequest(
    this.nodeCount,
    this.edges,
    this.width,
    this.height,
    this.iterations, {
    this.clusterId,
    this.edgeWeight,
  });
  final int nodeCount;
  final List<(int, int)> edges;
  final double width;
  final double height;
  final int iterations;
  final Int32List? clusterId;
  final Float64List? edgeWeight;
}

/// Top-level entry for `compute()` — runs the layout off the UI thread.
Float64List runForceLayout(LayoutRequest r) => forceDirectedFlat(
  r.nodeCount,
  r.edges,
  r.width,
  r.height,
  r.iterations,
  clusterId: r.clusterId,
  edgeWeight: r.edgeWeight,
);

class GraphPainter extends CustomPainter {
  GraphPainter({
    required this.graph,
    required this.positions,
    required this.selectedPath,
    required this.colorScheme,
    required this.labelStyle,
    required this.onSelect,
    required this.transform,
    required this.viewport,
    this.visibleEdgeKinds = const {
      GraphEdgeKind.link,
      GraphEdgeKind.citation,
      GraphEdgeKind.tag,
      GraphEdgeKind.read,
      GraphEdgeKind.finished,
      GraphEdgeKind.added,
      GraphEdgeKind.cooccurs,
      GraphEdgeKind.partOf,
    },
    this.communities,
    this.lens = AtlasLens.topic,
    this.layout,
    this.query = '',
    this.clusterNames = const {},
    this.clusters,
    this.nodeColors = const {},
  }) : super(repaint: transform);

  /// See [GraphView.nodeColors].
  final Map<String, Color> nodeColors;

  static const nodeRadius = 22.0;

  final NoteGraph graph;
  final Map<String, Offset> positions;
  final String? selectedPath;
  final ColorScheme colorScheme;
  final TextStyle labelStyle;
  final ValueChanged<String> onSelect;
  final Set<GraphEdgeKind> visibleEdgeKinds;

  /// Community assignment for the Topic lens and the zones.
  final CommunityMap? communities;

  /// What node colour means.
  final AtlasLens lens;

  /// Null keeps the old behaviour: a graph with day nodes is a timeline.
  final GraphLayout? layout;

  /// Atlas search: nodes whose title does not match are drawn dimmed. Never
  /// changes positions or the graph.
  final String query;

  /// Cluster label -> the user's name, for zone labels.
  final Map<String, String> clusterNames;

  /// Collapsed-view aggregates. When non-null and the view is zoomed out past
  /// [kLodZoomThreshold], each community draws as one zone glyph instead of its
  /// nodes. Null ⇒ always draw individual nodes.
  final List<ClusterAgg>? clusters;

  /// Live view transform (also the repaint signal) — lets `paint` read the
  /// current zoom to pick the LOD and to keep zone labels a constant size.
  final TransformationController transform;

  /// Viewport size, for culling off-screen nodes when zoomed in.
  final Size viewport;

  /// Concept/work hubs render larger than note dots so they read as hubs.
  static double _radiusFor(GraphNode node) =>
      node.kind == GraphNodeKind.note ? 12.0 : nodeRadius;

  Color _colorForSlot(int slot, int total) =>
      colorForSlot(slot, total, colorScheme);

  /// Visible region in canvas coords, from the translate+scale view transform
  /// (no rotation), padded so nodes near the edge aren't popped.
  Rect _cullRect() {
    final m = transform.value;
    final s = m.getMaxScaleOnAxis();
    if (s <= 0) return Rect.largest;
    final tx = m.storage[12];
    final ty = m.storage[13];
    return Rect.fromLTRB(
      (0 - tx) / s,
      (0 - ty) / s,
      (viewport.width - tx) / s,
      (viewport.height - ty) / s,
    ).inflate(160);
  }

  /// Collapsed LOD: one translucent zone + solid core + `name · N` label per
  /// community, plus unclustered nodes as faint dots. [scale] keeps labels a
  /// constant on-screen size.
  void _paintZones(Canvas canvas, double scale) {
    final aggs = clusters!;
    final total = communities!.clusterOrder.length;

    // Unclustered ("isolated topics") nodes first, as faint dots under the zones
    // — they're already summarised by the "N isolated topics" chip, so keep them
    // quiet. Drawn before zones so a zone's tint sits on top of any overlap.
    final c = communities!;
    for (final node in graph.nodes) {
      if (clusterLabelOf(node, c) != null) continue;
      if (positions[node.path] case final center?) {
        canvas.drawCircle(
          center,
          4,
          Paint()..color = colorScheme.outline.withValues(alpha: 0.28),
        );
      }
    }

    // Zones + cores (translucent areas may overlap harmlessly).
    for (final agg in aggs) {
      final color = _colorForSlot(agg.colorSlot, total);
      canvas.drawCircle(
        agg.core,
        agg.radius,
        Paint()..color = color.withValues(alpha: 0.16),
      );
      canvas.drawCircle(
        agg.core,
        agg.radius,
        Paint()
          ..color = color.withValues(alpha: 0.45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 / scale,
      );
      canvas.drawCircle(agg.core, nodeRadius, Paint()..color = color);
    }

    // Labels last, biggest community first (aggs are ordered largest→smallest),
    // greedily skipping any that would collide with one already placed. Rects are
    // constant on-screen size, so zooming in naturally reveals more labels.
    // ponytail: greedy O(kept²) placement; fine for dozens of clusters.
    final placed = <Rect>[];
    for (final agg in aggs) {
      final tp = TextPainter(
        text: TextSpan(
          text: clusterNames[agg.label] ?? prettyGraphLabel(agg.label),
          style: TextStyle(
            color: colorScheme.onSurface,
            fontSize: kZoneLabelPx / scale,
            fontWeight: FontWeight.w600,
          ),
          children: [
            TextSpan(
              text: ' · ${agg.count}',
              style: TextStyle(
                color: colorScheme.onSurface.withValues(
                  alpha: kGraphCountAlpha,
                ),
                fontSize: kZoneLabelPx * kGraphCountScale / scale,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(agg.radius * 2, 120 / scale));
      final topLeft = agg.core + Offset(-tp.width / 2, agg.radius + 4 / scale);
      final rect = (topLeft & Size(tp.width, tp.height)).inflate(4 / scale);
      if (placed.any(rect.overlaps)) continue;
      placed.add(rect);
      // Faint backing plate so a label stays readable over a zone tint.
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(4 / scale)),
        Paint()..color = colorScheme.surface.withValues(alpha: 0.72),
      );
      tp.paint(canvas, topLeft);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final scale = transform.value.getMaxScaleOnAxis();
    final aggs = clusters;
    if (communities != null &&
        aggs != null &&
        aggs.length >= 2 &&
        !graph.nodes.any((node) => node.noteKind == 'proposed') &&
        scale < kLodZoomThreshold) {
      _paintZones(canvas, scale);
      return;
    }
    final cull = _cullRect();
    // Timeline notes are always labelled; in portrait the label sits to the
    // right of the node (the vertical timeline reads like a list), each note
    // is drawn joined only to the day it is listed under, and its other days
    // go on a second label line instead of long crossing lines.
    final activeLayout = layout ?? _sniffLayout(graph);
    final timeline = activeLayout == GraphLayout.timeline;
    final alwaysLabel = timeline || activeLayout == GraphLayout.tree;
    final sideLabels = timeline && size.height > size.width;
    final treeColumn =
        activeLayout == GraphLayout.tree && size.height > size.width;
    final rowDay = <String, String>{};
    final dayNotes = <String, List<String>>{};
    if (sideLabels) {
      for (final e in graph.edges) {
        if (!e.from.startsWith('day:')) continue;
        final current = rowDay[e.to];
        if (current == null || e.from.compareTo(current) > 0) {
          rowDay[e.to] = e.from;
        }
        final what = switch (e.kind) {
          GraphEdgeKind.read => 'opened',
          GraphEdgeKind.finished => 'finished',
          _ => 'added',
        };
        dayNotes
            .putIfAbsent(e.to, () => [])
            .add('$what ${e.from.substring(9)}');
      }
    }
    final dimmed = <String>{
      for (final node in graph.nodes)
        if (!atlasNodeMatches(node, query)) node.path,
    };
    for (final edge in graph.edges) {
      if (!visibleEdgeKinds.contains(edge.kind)) continue;
      if (sideLabels && rowDay[edge.to] != edge.from) continue;
      final from = positions[edge.from];
      final to = positions[edge.to];
      if (from == null || to == null) continue;
      if (!cull.contains(from) && !cull.contains(to)) continue;
      final connected = edge.from == selectedPath || edge.to == selectedPath;
      final paint = Paint()
        ..color = edge.status == KnowledgeStatus.proposed
            ? edgeColor(
                edge.kind,
                colorScheme.brightness,
              ).withValues(alpha: 0.5)
            : connected
            ? colorScheme.primary
            : edgeColor(
                edge.kind,
                colorScheme.brightness,
              ).withValues(alpha: 0.45)
        // A co-occurrence edge is as thick as the notes two topics share.
        ..strokeWidth = connected
            ? 2.5
            : edge.kind == GraphEdgeKind.cooccurs
            ? (1 + edge.weight / 4).clamp(1.0, 4.0)
            : 1;
      if (dimmed.contains(edge.from) && dimmed.contains(edge.to)) {
        paint.color = paint.color.withValues(
          alpha: paint.color.a * kGraphDimAlpha,
        );
      }
      if (edge.kind == GraphEdgeKind.citation ||
          edge.status == KnowledgeStatus.proposed) {
        _drawDashedLine(canvas, from, to, paint);
      } else {
        canvas.drawLine(from, to, paint);
      }
    }

    final neighbors = <String>{};
    for (final edge in graph.edges) {
      if (!visibleEdgeKinds.contains(edge.kind)) continue;
      if (edge.from == selectedPath) neighbors.add(edge.to);
      if (edge.to == selectedPath) neighbors.add(edge.from);
    }
    final labelRects = <Rect>[];
    for (final node in graph.nodes) {
      final center = positions[node.path];
      if (center == null) continue;
      if (!cull.contains(center)) continue;
      final selected = node.path == selectedPath;
      final related = selected || neighbors.contains(node.path);
      final isEntity = node.kind != GraphNodeKind.note;
      final isProposed = node.noteKind == 'proposed';
      final radius = _radiusFor(node);
      final baseColor =
          nodeColors[node.path] ??
          lensColor(node, lens, colorScheme, communities: communities) ??
          (isEntity
              ? colorScheme.tertiaryContainer
              : colorScheme.secondaryContainer);
      final dim = dimmed.contains(node.path) ? kGraphDimAlpha : 1.0;
      Color faded(Color c) => c.withValues(alpha: c.a * dim);
      final fill = Paint()
        ..color = faded(
          selected
              ? colorScheme.primary
              : baseColor.withValues(
                  alpha:
                      baseColor.a *
                      (selectedPath == null || related ? 1 : 0.35),
                ),
        );
      final stroke = Paint()
        ..color = faded(
          selected
              ? colorScheme.primary
              : (isEntity ? colorScheme.tertiary : colorScheme.outline),
        )
        ..style = PaintingStyle.stroke
        ..strokeWidth = selected ? 3 : 1;
      if (isProposed) {
        final circle = Path()
          ..addOval(Rect.fromCircle(center: center, radius: radius));
        for (final metric in circle.computeMetrics()) {
          for (var start = 0.0; start < metric.length; start += 8) {
            canvas.drawPath(
              metric.extractPath(start, math.min(start + 4, metric.length)),
              stroke,
            );
          }
        }
      } else {
        canvas.drawCircle(center, radius, fill);
        canvas.drawCircle(center, radius, stroke);
      }
      if (node.problemCount > 0) {
        canvas.drawCircle(
          center,
          radius + 3,
          Paint()
            ..color = colorScheme.error
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }

      // Note labels appear only near the selection to cut clutter; concept/work
      // hubs are always labelled so the map reads as a set of named topics.
      if (!related && !isEntity && !isProposed && !alwaysLabel) continue;
      final title = node.kind == GraphNodeKind.concept
          ? prettyGraphLabel(node.title)
          : node.title;
      final textPainter = TextPainter(
        text: TextSpan(
          text: title,
          style: labelStyle.copyWith(
            color: faded(
              isProposed ? colorScheme.onSurfaceVariant : colorScheme.onSurface,
            ),
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
          ),
          children: [
            // Concept/work hubs carry an article-count badge ("Esp32 · 31").
            if (isEntity && node.count > 0)
              TextSpan(
                text: ' · ${node.count}',
                style: TextStyle(
                  color: colorScheme.onSurface.withValues(
                    alpha: kGraphCountAlpha * dim,
                  ),
                  fontSize: labelStyle.fontSize! * kGraphCountScale,
                  fontWeight: FontWeight.w500,
                ),
              ),
          ],
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      );
      if ((sideLabels && !isEntity) || treeColumn) {
        final maxWidth = math.max(40.0, size.width - center.dx - radius - 12);
        final days = (dayNotes[node.path] ?? <String>[])..sort();
        if (days.isEmpty) {
          textPainter
            ..textAlign = TextAlign.left
            ..layout(maxWidth: maxWidth);
          final offset = center + Offset(radius + 6, -textPainter.height / 2);
          final rect = offset & Size(textPainter.width, textPainter.height);
          if (!labelRects.any(rect.overlaps)) {
            labelRects.add(rect);
            textPainter.paint(canvas, offset);
          }
          continue;
        }
        final daysPainter = TextPainter(
          text: TextSpan(
            text: days.join(' · '),
            style: labelStyle.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.6 * dim),
              fontSize: labelStyle.fontSize! * kGraphCountScale,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: maxWidth);
        textPainter
          ..textAlign = TextAlign.left
          ..layout(maxWidth: maxWidth);
        final top = -(textPainter.height + daysPainter.height) / 2;
        final left = radius + 6;
        final rect =
            (center + Offset(left, top)) &
            Size(
              math.max(textPainter.width, daysPainter.width),
              textPainter.height + daysPainter.height,
            );
        if (labelRects.any(rect.overlaps)) continue;
        labelRects.add(rect);
        textPainter.paint(canvas, center + Offset(left, top));
        daysPainter.paint(
          canvas,
          center + Offset(left, top + textPainter.height),
        );
        continue;
      }
      textPainter.layout(maxWidth: 96);
      final offset = center + Offset(-textPainter.width / 2, radius + 4);
      final rect = offset & Size(textPainter.width, textPainter.height);
      if (!labelRects.any(rect.overlaps)) {
        labelRects.add(rect);
        textPainter.paint(canvas, offset);
      }
    }
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder =>
      (size) => [
        for (final node in graph.nodes)
          if (positions[node.path] case final center?)
            CustomPainterSemantics(
              rect: Rect.fromCircle(
                center: center,
                radius: _radiusFor(node) + 8,
              ),
              properties: SemanticsProperties(
                label: node.problemCount > 0
                    ? '${node.title} (${node.problemCount} problems)'
                    : node.title,
                textDirection: TextDirection.ltr,
                button: true,
                selected: node.path == selectedPath,
                onTap: () => onSelect(node.path),
              ),
            ),
      ];

  @override
  bool shouldRepaint(covariant GraphPainter oldDelegate) =>
      graph != oldDelegate.graph ||
      positions != oldDelegate.positions ||
      selectedPath != oldDelegate.selectedPath ||
      layout != oldDelegate.layout ||
      query != oldDelegate.query ||
      colorScheme != oldDelegate.colorScheme ||
      labelStyle != oldDelegate.labelStyle ||
      clusters != oldDelegate.clusters ||
      !mapEquals(nodeColors, oldDelegate.nodeColors) ||
      viewport != oldDelegate.viewport ||
      !setEquals(visibleEdgeKinds, oldDelegate.visibleEdgeKinds);

  @override
  bool shouldRebuildSemantics(covariant GraphPainter oldDelegate) =>
      graph != oldDelegate.graph ||
      positions != oldDelegate.positions ||
      selectedPath != oldDelegate.selectedPath;
}

/// Edge stroke color for [kind] on [brightness]. Public (rather than the
/// `_edgeColor` this used to be) so `test/contrast_test.dart` can assert on
/// the real values instead of a duplicated set of literals. The light-mode
/// values are contrast-floored at 3:1 against the app's light surface
/// (`#F8FAFC`) — that test enforces it, so don't drop one back below the bar.
/// The dark branch already clears 9.16–12.95:1 and is left alone.
Color edgeColor(GraphEdgeKind kind, Brightness brightness) =>
    brightness == Brightness.dark
    ? switch (kind) {
        GraphEdgeKind.link => const Color(0xFFE0E0E0),
        GraphEdgeKind.citation => const Color(0xFFC5CAE9),
        GraphEdgeKind.tag => const Color(0xFFB2DFDB),
        GraphEdgeKind.read => const Color(0xFF80CBC4), // read-on-day = teal
        GraphEdgeKind.finished => const Color(
          0xFFFFB74D,
        ), // finished-on-day = amber
        GraphEdgeKind.added => const Color(0xFFBCAAA4), // added-on-day = brown
        GraphEdgeKind.cooccurs => const Color(0xFFCE93D8), // shared notes
        GraphEdgeKind.partOf => const Color(0xFF90A4AE), // part-of = blue grey
      }
    : switch (kind) {
        GraphEdgeKind.link => const Color(0xFF757575),
        GraphEdgeKind.citation => const Color(0xFF5C6BC0),
        GraphEdgeKind.tag => const Color(0xFF00897B),
        // Darker than `tag` so the two teals stay distinguishable now that
        // both had to move to clear 3:1.
        GraphEdgeKind.read => const Color(0xFF00695C),
        GraphEdgeKind.finished => const Color(0xFFE65100),
        GraphEdgeKind.added => const Color(0xFF6D4C41),
        GraphEdgeKind.cooccurs => const Color(0xFF7B1FA2),
        GraphEdgeKind.partOf => const Color(0xFF455A64),
      };

void _drawDashedLine(Canvas canvas, Offset from, Offset to, Paint paint) {
  const dashLength = 6.0;
  const gapLength = 4.0;
  final total = (to - from).distance;
  if (total == 0) return;
  final direction = (to - from) / total;
  var drawn = 0.0;
  while (drawn < total) {
    final segmentEnd = math.min(drawn + dashLength, total);
    canvas.drawLine(
      from + direction * drawn,
      from + direction * segmentEnd,
      paint,
    );
    drawn = segmentEnd + gapLength;
  }
}

/// Tappable legend that doubles as an edge-kind visibility filter.
class GraphLegend extends StatelessWidget {
  const GraphLegend({
    super.key,
    required this.visibleKinds,
    required this.presentKinds,
    required this.onToggle,
  });

  final Set<GraphEdgeKind> visibleKinds;

  /// Edge kinds that actually appear in the graph, so legend chips for kinds
  /// with no edges are hidden instead of shown disabled.
  final Set<GraphEdgeKind> presentKinds;
  final ValueChanged<GraphEdgeKind> onToggle;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: kSpace8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      if (presentKinds.contains(GraphEdgeKind.link))
        _LegendEntry(
          kind: GraphEdgeKind.link,
          color: edgeColor(GraphEdgeKind.link, Theme.of(context).brightness),
          label: 'Links',
          hint: 'Notes that link to each other with [[ ]]',
          selected: visibleKinds.contains(GraphEdgeKind.link),
          onToggle: onToggle,
        ),
      if (presentKinds.contains(GraphEdgeKind.citation))
        _LegendEntry(
          kind: GraphEdgeKind.citation,
          color: edgeColor(
            GraphEdgeKind.citation,
            Theme.of(context).brightness,
          ),
          label: 'Cites',
          hint: 'A note cites this source',
          dashed: true,
          selected: visibleKinds.contains(GraphEdgeKind.citation),
          onToggle: onToggle,
        ),
      if (presentKinds.contains(GraphEdgeKind.tag))
        _LegendEntry(
          kind: GraphEdgeKind.tag,
          color: edgeColor(GraphEdgeKind.tag, Theme.of(context).brightness),
          label: 'Same tag',
          hint: 'Notes that share a tag',
          selected: visibleKinds.contains(GraphEdgeKind.tag),
          onToggle: onToggle,
        ),
      // `read` edges (timeline "opened this on day X" graphs) are drawn and
      // togglable via `_visibleKinds` like the other three kinds — without
      // this entry they were visible and filterable but never explained.
      if (presentKinds.contains(GraphEdgeKind.read))
        _LegendEntry(
          kind: GraphEdgeKind.read,
          color: edgeColor(GraphEdgeKind.read, Theme.of(context).brightness),
          label: 'Read on',
          hint: 'Day you opened this note',
          selected: visibleKinds.contains(GraphEdgeKind.read),
          onToggle: onToggle,
        ),
      if (presentKinds.contains(GraphEdgeKind.finished))
        _LegendEntry(
          kind: GraphEdgeKind.finished,
          color: edgeColor(
            GraphEdgeKind.finished,
            Theme.of(context).brightness,
          ),
          label: 'Finished on',
          hint: 'Day you finished reading this',
          selected: visibleKinds.contains(GraphEdgeKind.finished),
          onToggle: onToggle,
        ),
      if (presentKinds.contains(GraphEdgeKind.added))
        _LegendEntry(
          kind: GraphEdgeKind.added,
          color: edgeColor(GraphEdgeKind.added, Theme.of(context).brightness),
          label: 'Added on',
          hint: 'Day this note was added',
          selected: visibleKinds.contains(GraphEdgeKind.added),
          onToggle: onToggle,
        ),
      if (presentKinds.contains(GraphEdgeKind.cooccurs))
        _LegendEntry(
          kind: GraphEdgeKind.cooccurs,
          color: edgeColor(
            GraphEdgeKind.cooccurs,
            Theme.of(context).brightness,
          ),
          label: 'Shared notes',
          hint: 'Topics that appear on the same notes; thicker = more notes',
          selected: visibleKinds.contains(GraphEdgeKind.cooccurs),
          onToggle: onToggle,
        ),
      if (presentKinds.contains(GraphEdgeKind.partOf))
        _LegendEntry(
          kind: GraphEdgeKind.partOf,
          color: edgeColor(GraphEdgeKind.partOf, Theme.of(context).brightness),
          label: 'Part of',
          hint: 'A note is part of this one',
          selected: visibleKinds.contains(GraphEdgeKind.partOf),
          onToggle: onToggle,
        ),
    ],
  );
}

class _LegendEntry extends StatelessWidget {
  const _LegendEntry({
    required this.kind,
    required this.color,
    required this.label,
    required this.selected,
    required this.onToggle,
    required this.hint,
    this.dashed = false,
  });

  final GraphEdgeKind kind;
  final Color color;
  final String label;
  final bool selected;
  final bool dashed;
  final ValueChanged<GraphEdgeKind> onToggle;
  final String hint;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: hint,
    child: FilterChip(
      avatar: SizedBox(
        width: 16,
        height: 10,
        child: CustomPaint(
          painter: _SwatchPainter(color: color, dashed: dashed),
        ),
      ),
      label: Text(label),
      labelStyle: Theme.of(context).textTheme.labelSmall,
      visualDensity: VisualDensity.compact,
      selected: selected,
      onSelected: (_) => onToggle(kind),
    ),
  );
}

class _SwatchPainter extends CustomPainter {
  const _SwatchPainter({required this.color, required this.dashed});

  final Color color;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2;
    final y = size.height / 2;
    final from = Offset(0, y);
    final to = Offset(size.width, y);
    if (dashed) {
      _drawDashedLine(canvas, from, to, paint);
    } else {
      canvas.drawLine(from, to, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SwatchPainter oldDelegate) =>
      color != oldDelegate.color || dashed != oldDelegate.dashed;
}

/// Why [selectedPath] is connected to [rootPath], for the selected-node bar.
/// Returns null when there is no reason to show (or the two paths match).
String? connectionReason(
  NoteGraph graph,
  String? rootPath,
  String selectedPath,
) {
  if (rootPath == null || rootPath == selectedPath) return null;
  final titleOf = <String, String>{
    for (final node in graph.nodes) node.path: node.title,
  };
  String t(String path) => titleOf[path] ?? path;

  final selected = graph.nodes
      .where((node) => node.path == selectedPath)
      .firstOrNull;
  final reasons = <String>[];

  for (final edge in graph.edges) {
    final isLinked = edge.from == rootPath && edge.to == selectedPath;
    final isLinkedBack = edge.from == selectedPath && edge.to == rootPath;
    if (edge.kind == GraphEdgeKind.link) {
      if (edge.status == KnowledgeStatus.proposed &&
          (isLinked || isLinkedBack)) {
        reasons.add('Suggested link (not yet accepted)');
      } else if (edge.mutual && (isLinked || isLinkedBack)) {
        reasons.add('Linked both ways');
      } else {
        if (isLinked) reasons.add('This note links to it');
        if (isLinkedBack) reasons.add('It links to this note');
      }
    } else if (edge.kind == GraphEdgeKind.citation) {
      if (isLinked) reasons.add('Cited by this note');
      if (isLinkedBack) reasons.add('It cites this note');
    }
    if (edge.kind == GraphEdgeKind.partOf) {
      // The edge runs child to parent.
      if (isLinked) reasons.add('It contains this note');
      if (isLinkedBack) reasons.add('This note contains it');
      continue;
    }
    if (edge.kind == GraphEdgeKind.cooccurs) {
      if (isLinked || isLinkedBack) {
        reasons.add('Together on ${edge.weight} notes');
      }
    } else if ((isLinked || isLinkedBack) &&
        selected?.kind == GraphNodeKind.concept) {
      reasons.add('Tag #${t(selectedPath)}');
    }
  }

  // Shared concept: a concept node linked (any direction) to both the root and
  // the selected note. Scan each concept once for both connections.
  for (final node in graph.nodes) {
    if (node.kind != GraphNodeKind.concept) continue;
    final cPath = node.path;
    var linksRoot = false;
    var linksSelected = false;
    for (final edge in graph.edges) {
      if (edge.from == cPath && edge.to == rootPath ||
          edge.from == rootPath && edge.to == cPath) {
        linksRoot = true;
      }
      if (edge.from == cPath && edge.to == selectedPath ||
          edge.from == selectedPath && edge.to == cPath) {
        linksSelected = true;
      }
    }
    if (linksRoot && linksSelected) {
      reasons.add('Both tagged #${t(cPath)}');
    }
  }

  if (reasons.isEmpty) return null;
  return reasons.toSet().take(3).join(' · ');
}
