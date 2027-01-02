import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'ds/constants.dart';
import 'package:flutter/semantics.dart';
import 'package:anthorum_core/graph.dart';
import 'package:anthorum_core/anthorum_core.dart' show KnowledgeStatus;

import 'atlas.dart';
import 'ds/snack.dart';
import 'graph_layout.dart';
import 'widgets/graph_label.dart';
import 'ds/app_icons.dart';
import 'ds/app_empty_state.dart';
import 'ds/loading.dart';

export 'graph_layout.dart';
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
        timelineNewestDays,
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
    this.onConnections,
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

  /// Shows how the chosen page connects to others; null hides the button.
  final ValueChanged<String>? onConnections;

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

  /// Tenths of [_dotZoom]; a new step moves the places a screen reader taps.
  int _zoomStep = 10;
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

  /// What the legend hides where nobody keeps [GraphView.atlas].
  late Set<GraphEdgeKind> _hiddenHere = widget.atlas.hiddenEdges;

  Set<GraphEdgeKind> get _hidden =>
      widget.onAtlasChanged == null ? _hiddenHere : widget.atlas.hiddenEdges;

  Set<GraphEdgeKind> get _visibleKinds =>
      GraphEdgeKind.values.toSet().difference(_hidden);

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

  /// Network draws zones from afar: there the zones keep apart, and loose
  /// members would widen them. A small box shows its dots at once: then the
  /// dots keep apart, as on the other maps.
  Map<String, Offset> _place(
    Map<String, Offset> pos,
    NoteGraph graph,
    Size viewport,
  ) {
    final zones = _zoneCommunities;
    bool opensAsZones(Map<String, Offset> at) =>
        clusterAggregates(graph, at, zones!).length >= 2 &&
        graphFitScale(pointBounds(at.values), viewport) < kLodZoomThreshold;
    if (zones != null) {
      final apart = separateZones(pos, graph, zones);
      if (opensAsZones(apart)) return apart;
    }
    final spread = spreadDots(pos, graph, viewport);
    return zones != null && opensAsZones(spread)
        ? separateZones(spread, graph, zones)
        : spread;
  }

  /// Computes positions once per node-set: inline for small graphs, in an
  /// isolate for large ones. While a filter relayout runs, the old positions
  /// stay on screen ([_stale]) instead of a spinner.
  void _ensureLayout(NoteGraph graph, Size viewport) {
    if ((_positions != null && !_stale) || _laying) return;
    final canvas = graphCanvasSize(graph, viewport, layout: _layout);
    final instant = instantPositions(_layout, graph);
    if (instant != null) {
      _stale = false;
      _positions = instant;
      _positionsCanvas = canvas;
      return;
    }
    final plan = planGraphLayout(graph, canvas, communities: _zoneCommunities);
    void land(Map<String, Offset> pos) {
      _stale = false;
      _positions = _place(pos, graph, _free(viewport));
      _positionsCanvas = boundsCanvas(_positions!);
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
  bool get _showsZones =>
      _zoneCommunities != null &&
      (_clusters?.length ?? 0) >= 2 &&
      _transform.value.getMaxScaleOnAxis() < kLodZoomThreshold;

  double get _dotZoom =>
      graphDotZoom(widget.graph, _layout, _transform.value.getMaxScaleOnAxis());

  void _onTransform() {
    final collapsed = _showsZones;
    final zoomStep = (_dotZoom * 10).ceil();
    if (collapsed == _collapsed && zoomStep == _zoomStep) return;
    setState(() {
      _collapsed = collapsed;
      _zoomStep = zoomStep;
    });
  }

  @override
  void didUpdateWidget(covariant GraphView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSelectedPath != widget.initialSelectedPath &&
        widget.initialSelectedPath != null) {
      _selectedPath = widget.initialSelectedPath;
      // Opening a folder of the size graph selects it and shows what is in it.
      if (!_sameNodes(oldWidget.graph.nodes, widget.graph.nodes) ||
          oldWidget.atlas.map != widget.atlas.map) {
        _invalidateLayout(
          keepOld:
              oldWidget.atlas.map == widget.atlas.map && _positions != null,
        );
      }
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
    // Topics are worked out after the pages: the places stay, the zones don't.
    if (!identical(oldWidget.communities, widget.communities) &&
        _positions != null &&
        !_stale) {
      _refreshClusters(widget.graph);
      _collapsed = _showsZones;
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
      return switch (widget.atlas.map) {
        'timeline' => const AppEmptyState(
          icon: AppIcons.graph,
          title: 'Nothing read yet',
          hint: 'Articles you open or finish appear here, day by day.',
        ),
        // Only the open page has none near it; the others may have many links.
        'local' when widget.onAtlasChanged != null => AppEmptyState(
          icon: AppIcons.graph,
          title: 'Nothing near this page',
          hint: 'Nearby shows the pages that the open page is linked with.',
          primaryAction: FilledButton(
            onPressed: () =>
                widget.onAtlasChanged!(widget.atlas.copyWith(map: 'allFiles')),
            child: const Text('Show all pages'),
          ),
        ),
        _ => const AppEmptyState(
          icon: AppIcons.graph,
          title: 'Graph is empty',
          hint: 'Link pages to each other and they appear here.',
        ),
      };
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
                onToggle: (kind) {
                  final hidden = toggled(_hidden, kind);
                  if (widget.onAtlasChanged case final change?) {
                    change(widget.atlas.copyWith(hiddenEdges: hidden));
                  } else {
                    setState(() => _hiddenHere = hidden);
                  }
                },
              ),
              if (widget.onExportSvg != null)
                IconButton(
                  tooltip: 'Export SVG',
                  icon: const Icon(Icons.ios_share),
                  // Positions land during layout, after this row builds:
                  // read them on tap.
                  onPressed: () {
                    final positions = _positions;
                    if (positions == null) {
                      showSnack(context, 'The graph is still being drawn.');
                      return;
                    }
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
                '${displayGraph.nodes.length} ${displayGraph.nodes.length == 1 ? 'page' : 'pages'} in part-of relations',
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
                  child: MaterialBanner(
                    backgroundColor: null,
                    elevation: kElevation2,
                    content: Text(
                      total > shown
                          ? 'Showing the $shown best-linked of $total pages. '
                                'Filters or Nearby show the rest.'
                          : '$shown pages in view — this can get hard to read.',
                    ),
                    actions: [
                      if (widget.onAtlasChanged != null)
                        TextButton(
                          onPressed: () => widget.onAtlasChanged!(
                            widget.atlas.copyWith(map: 'local'),
                          ),
                          child: const Text('Nearby'),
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
                      // A suggested link asks its own question: its answers
                      // and the title need the room on a phone.
                      final asks =
                          proposed && widget.onAcceptSuggestion != null;
                      void open() {
                        if (selected.noteKind == 'proposed' &&
                            widget.onProposedTap != null) {
                          widget.onProposedTap!(selected.path);
                        } else {
                          widget.onOpenPath(selected.path);
                        }
                      }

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
                                  child: TextButton(
                                    onPressed: () =>
                                        widget.onAcceptSuggestion!(from, to),
                                    child: const Text('Accept'),
                                  ),
                                ),
                              if (proposed &&
                                  from != null &&
                                  widget.onRejectSuggestion != null)
                                Tooltip(
                                  message: 'Reject suggested link',
                                  child: TextButton(
                                    onPressed: () =>
                                        widget.onRejectSuggestion!(from, to),
                                    child: const Text('Reject'),
                                  ),
                                ),
                              if (widget.onConnections != null &&
                                  !asks &&
                                  selected.kind == GraphNodeKind.note &&
                                  selected.noteKind != 'proposed')
                                IconButton(
                                  key: const Key('graph-connections'),
                                  tooltip: 'How it connects',
                                  icon: const Icon(Icons.route_outlined),
                                  onPressed: () =>
                                      widget.onConnections!(selected.path),
                                ),
                              if (asks)
                                IconButton(
                                  key: const Key('graph-open'),
                                  tooltip: 'Open',
                                  onPressed: open,
                                  icon: const Icon(Icons.open_in_new),
                                )
                              else
                                FilledButton.tonalIcon(
                                  key: const Key('graph-open'),
                                  onPressed: open,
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
                // The painter names each page; a tap without a place is no button.
                excludeFromSemantics: true,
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
                    zoomStep: _zoomStep,
                    nodeColors: widget.nodeColors,
                  ),
                ),
              ),
            ),
            // The rings are not drawn while the map shows zones.
            if (!_collapsed &&
                displayGraph.nodes.any((n) => n.problemCount > 0))
              Positioned(
                top: kSpace8,
                left: kSpace16,
                right: kSpace16 + kMinTapTarget,
                child: IgnorePointer(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: kMinTapTarget),
                    child: Row(
                      spacing: kSpace8,
                      children: [
                        Container(
                          width: kIconDense,
                          height: kIconDense,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: scheme.error, width: 2),
                          ),
                        ),
                        Flexible(
                          child: Text(
                            'Red ring: this page has a problem',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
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

  /// [viewport] without the bar of the selected page that lies over it.
  Size _free(Size viewport) =>
      widget.graph.nodes.any((n) => n.path == _selectedPath)
      ? Size(viewport.width, math.max(1, viewport.height - kMinTapTarget))
      : viewport;

  void _fit(Size viewport, Size canvas, {bool animate = false}) {
    void apply(Matrix4 end) =>
        animate ? _animateTo(end) : _transform.value = end;
    if (_layout == GraphLayout.timeline || _layout == GraphLayout.tree) {
      // A list: fit the width, start at the top, the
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
    final points = _positions?.values ?? const <Offset>[];
    var box = points.isEmpty ? Offset.zero & canvas : pointBounds(points);
    for (final zone in _clusters ?? const <ClusterAgg>[]) {
      box = box.expandToInclude(
        Rect.fromCircle(center: zone.core, radius: zone.radius),
      );
    }
    final free = _free(viewport);
    final scale = graphFitScale(box, free);
    // The name hangs under its dot: the middle of the picture is lower.
    final low = (kDotReach.bottom - kDotReach.top) / 2 * math.max(1.0, scale);
    apply(
      Matrix4.identity()
        ..translateByDouble(
          free.width / 2 - box.center.dx * scale,
          free.height / 2 - low - box.center.dy * scale,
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
    final node = hitGraphNode(widget.graph, positions, point, zoom: _dotZoom);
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

/// The node under [point]: the nearest one whose own circle (plus an 8 px
/// touch margin) contains it, so a small note next to a hub can be tapped.
///
/// [zoom] is [graphDotZoom]: what is drawn larger is also hit larger.
String? hitGraphNode(
  NoteGraph graph,
  Map<String, Offset> positions,
  Offset point, {
  double zoom = 1,
}) {
  String? best;
  var bestDistance = double.infinity;
  for (final node in graph.nodes) {
    final center = positions[node.path];
    if (center == null) continue;
    final distance = (center - point).distance;
    if (distance <= GraphPainter._reachOf(node, zoom) &&
        distance < bestDistance) {
      best = node.path;
      bestDistance = distance;
    }
  }
  return best;
}

/// How far a map is zoomed out, for what keeps its size on the screen: 1 when
/// it is not, and on a list (timeline, outline), whose rows have no room to
/// spare.
double graphDotZoom(NoteGraph graph, GraphLayout? layout, double scale) =>
    switch (layout ?? sniffLayout(graph)) {
      GraphLayout.timeline || GraphLayout.tree => 1,
      _ => scale.clamp(0.01, 1.0),
    };

/// Below this zoom scale the graph collapses each community into a single
/// "zone + core" glyph; at or above it, individual nodes render.
/// ponytail: tuned so the default `_fit` (whole-graph) view starts collapsed.
const kLodZoomThreshold = 0.6;

/// On-screen px for zone labels; divided by the live zoom so they stay a
/// constant readable size however far the view is zoomed out.
const kZoneLabelPx = 13.0;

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
    this.zoomStep = 10,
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

  /// Tenths of the zoom at the last build: a screen reader's places follow it.
  final int zoomStep;

  /// Viewport size, for culling off-screen nodes when zoomed in.
  final Size viewport;

  /// Concept/work hubs render larger than note dots so they read as hubs.
  static double _radiusFor(GraphNode node) =>
      node.kind == GraphNodeKind.note ? 12.0 : nodeRadius;

  /// How far from its middle a dot can be tapped.
  static double _reachOf(GraphNode node, double zoom) =>
      (_radiusFor(node) + 8) / zoom;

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
            fontFamily: labelStyle.fontFamily,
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
    final activeLayout = layout ?? sniffLayout(graph);
    final timeline = activeLayout == GraphLayout.timeline;
    final alwaysLabel = timeline || activeLayout == GraphLayout.tree;
    final treeColumn = activeLayout == GraphLayout.tree;
    final rowDay = timeline
        ? timelineNewestDays(graph.edges)
        : const <String, String>{};
    final dayNotes = <String, List<String>>{};
    if (timeline) {
      for (final e in graph.edges) {
        if (!e.from.startsWith('day:')) continue;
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
      if (timeline && rowDay[edge.to] != edge.from) continue;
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

    final zoom = graphDotZoom(graph, layout, scale);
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
      final radius = _radiusFor(node) / zoom;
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
        ..strokeWidth = (selected ? 3 : 1) / zoom;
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
          radius + 3 / zoom,
          Paint()
            ..color = colorScheme.error
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2 / zoom,
        );
      }
    }

    // Names after all dots, so that no dot covers one.
    for (final node in graph.nodes) {
      final center = positions[node.path];
      if (center == null || !cull.contains(center)) continue;
      final selected = node.path == selectedPath;
      final related = selected || neighbors.contains(node.path);
      final isEntity = node.kind != GraphNodeKind.note;
      final isProposed = node.noteKind == 'proposed';
      final radius = _radiusFor(node) / zoom;
      final dim = dimmed.contains(node.path) ? kGraphDimAlpha : 1.0;
      Color faded(Color c) => c.withValues(alpha: c.a * dim);
      // Note labels appear only near the selection to cut clutter; concept/work
      // hubs are always labelled so the map reads as a set of named topics.
      if (!related && !isEntity && !isProposed && !alwaysLabel) continue;
      // A tag reads as words; a folder keeps its own name.
      final title = node.path.startsWith('concept:')
          ? prettyGraphLabel(shortGraphPath(node.title))
          : isEntity
          ? shortGraphPath(node.title)
          : node.title;
      final textPainter = TextPainter(
        text: TextSpan(
          text: title,
          style: labelStyle.copyWith(
            fontSize: labelStyle.fontSize! / zoom,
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
                  fontSize: labelStyle.fontSize! * kGraphCountScale / zoom,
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
      if ((timeline && !isEntity) || treeColumn) {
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
              fontSize: labelStyle.fontSize! * kGraphCountScale / zoom,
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
      textPainter.layout(maxWidth: 96 / zoom);
      final offset = center + Offset(-textPainter.width / 2, radius + 4 / zoom);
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
                radius: _reachOf(node, zoomStep / 10),
              ),
              properties: SemanticsProperties(
                label: node.problemCount > 0
                    ? '${node.title} (${node.problemCount} '
                          '${node.problemCount == 1 ? 'problem' : 'problems'})'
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
      lens != oldDelegate.lens ||
      communities != oldDelegate.communities ||
      !mapEquals(clusterNames, oldDelegate.clusterNames) ||
      viewport != oldDelegate.viewport ||
      !setEquals(visibleEdgeKinds, oldDelegate.visibleEdgeKinds);

  @override
  bool shouldRebuildSemantics(covariant GraphPainter oldDelegate) =>
      graph != oldDelegate.graph ||
      positions != oldDelegate.positions ||
      selectedPath != oldDelegate.selectedPath ||
      zoomStep != oldDelegate.zoomStep;
}

/// Edge stroke color for [kind] on [brightness]. Public (rather than the
/// `_edgeColor` this used to be) so `test/design/contrast_test.dart` can assert on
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
          hint: 'Pages that link to each other with [[ ]]',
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
          hint: 'A page cites this source',
          dashed: true,
          selected: visibleKinds.contains(GraphEdgeKind.citation),
          onToggle: onToggle,
        ),
      if (presentKinds.contains(GraphEdgeKind.tag))
        _LegendEntry(
          kind: GraphEdgeKind.tag,
          color: edgeColor(GraphEdgeKind.tag, Theme.of(context).brightness),
          label: 'Same tag',
          hint: 'Pages that share a tag',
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
          hint: 'Day you opened this page',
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
          hint: 'Day this page was added',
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
          label: 'Shared pages',
          hint: 'Topics that appear on the same pages; thicker = more pages',
          selected: visibleKinds.contains(GraphEdgeKind.cooccurs),
          onToggle: onToggle,
        ),
      if (presentKinds.contains(GraphEdgeKind.partOf))
        _LegendEntry(
          kind: GraphEdgeKind.partOf,
          color: edgeColor(GraphEdgeKind.partOf, Theme.of(context).brightness),
          label: 'Part of',
          hint: 'A page is part of this one',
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
      // A check mark would cover the line that the chip explains.
      showCheckmark: false,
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
        if (isLinked) reasons.add('This page links to it');
        if (isLinkedBack) reasons.add('It links to this page');
      }
    } else if (edge.kind == GraphEdgeKind.citation) {
      if (isLinked) reasons.add('Cited by this page');
      if (isLinkedBack) reasons.add('It cites this page');
    }
    if (edge.kind == GraphEdgeKind.partOf) {
      // The edge runs child to parent.
      if (isLinked) reasons.add('It contains this page');
      if (isLinkedBack) reasons.add('This page contains it');
      continue;
    }
    if (edge.kind == GraphEdgeKind.cooccurs) {
      if (isLinked || isLinkedBack) {
        reasons.add('Together on ${edge.weight} pages');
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
