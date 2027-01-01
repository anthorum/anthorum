import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:flutter/semantics.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'package:anthorum_ui/graph.dart' show colorForSlot;
import 'package:anthorum_ui/widgets/graph_label.dart';
import 'package:anthorum_ui/ds/guarded.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/loading.dart';

/// A cell's fill: [base] lerped toward the surface by `0.35 + t`, where
/// `t = (0.18 * depth + (oddSibling ? 0.07 : 0)).clamp(0, 0.6)`.
@visibleForTesting
Color territoryCellFill({
  required Color base,
  required int depth,
  required bool oddSibling,
  required ColorScheme scheme,
}) {
  // Deeper levels fade toward the surface; alternate siblings a notch so
  // adjacent cells of one parent still separate without borders doing all
  // the work.
  final t = (0.18 * depth + (oddSibling ? 0.07 : 0.0)).clamp(0.0, 0.6);
  return Color.lerp(base, scheme.surface, 0.35 + t)!;
}

/// A cell's children are revealed once its on-screen area exceeds this square
/// (per-cell semantic zoom — big communities open earlier than small ones).
const kRevealPx = 180.0;

/// Zoomable Voronoi treemap of the vault: community → tag → note cells packed
/// into a screen-filling rectangle, deeper levels revealed by zooming. Tap a
/// cell to dive into it; tap a note cell to open the note.
class VoronoiView extends StatefulWidget {
  const VoronoiView({
    super.key,
    required this.index,
    required this.communities,
    required this.onOpenPath,
    required this.indexRevision,
    this.onOpenNotes,
    this.initialSelectedPath,
    this.onSelectionChanged,
    this.clusterNames = const {},
    this.lensFills = const {},
    this.onRenameCluster,
    @visibleForTesting this.computeLayout,
  });

  final VaultIndex index;

  /// Null while the community pass hasn't landed yet ⇒ placeholder.
  final CommunityMap? communities;
  final ValueChanged<String> onOpenPath;
  final ValueChanged<List<String>>? onOpenNotes;
  final String? initialSelectedPath;
  final ValueChanged<String?>? onSelectionChanged;

  /// cluster label -> user-chosen display name.
  final Map<String, String> clusterNames;

  /// Cluster label to lens base colour, from territoryLensColors.
  final Map<String, Color> lensFills;

  /// Called to persist a cluster rename (new label, new name). Null when
  /// renaming is disabled.
  final Future<void> Function(String label, String name)? onRenameCluster;

  /// Cache key: cells are retessellated only when this changes (or the
  /// viewport size does).
  final int indexRevision;

  /// Replaces the layout isolate in tests.
  final Future<VoronoiResult> Function(VoronoiRequest)? computeLayout;

  @override
  State<VoronoiView> createState() => _VoronoiViewState();
}

class _Cell {
  _Cell({
    required this.id,
    required this.label,
    required this.parent,
    required this.depth,
    required this.colorSlot,
    required this.count,
    required this.pts,
  }) : path = Path()..addPolygon(pts, true),
       bbox = _bboxOf(pts),
       area = _areaOf(pts),
       centroid = _centroidOf(pts);

  final String id;
  final String label;
  final int parent;
  final int depth;
  final int colorSlot;
  final int count;
  final List<Offset> pts;
  final Path path;
  final Rect bbox;
  final double area;
  final Offset centroid;
  final List<int> children = [];
  bool ready = false;
}

Rect _bboxOf(List<Offset> pts) {
  if (pts.isEmpty) return Rect.zero;
  var r = Rect.fromPoints(pts.first, pts.first);
  for (final p in pts.skip(1)) {
    r = r.expandToInclude(Rect.fromPoints(p, p));
  }
  return r;
}

double _areaOf(List<Offset> pts) {
  var sum = 0.0;
  for (var i = 0; i < pts.length; i++) {
    final a = pts[i], b = pts[(i + 1) % pts.length];
    sum += a.dx * b.dy - b.dx * a.dy;
  }
  return sum.abs() / 2;
}

Offset _centroidOf(List<Offset> pts) {
  if (pts.isEmpty) return Offset.zero;
  final (x, y) = polygonCentroid([for (final p in pts) (p.dx, p.dy)]);
  return Offset(x, y);
}

bool _containsPoint(List<Offset> pts, Offset p) =>
    containsConvex([for (final v in pts) (v.dx, v.dy)], (p.dx, p.dy));

/// Whether [cell]'s children are shown at the current zoom [scale].
bool _isOpen(_Cell cell, double scale) =>
    cell.ready &&
    cell.children.isNotEmpty &&
    cell.area * scale * scale > kRevealPx * kRevealPx;

class _VoronoiViewState extends State<VoronoiView>
    with SingleTickerProviderStateMixin {
  final _transform = TransformationController();
  late final AnimationController _zoomCtl;
  Animation<Matrix4>? _zoomAnim;

  List<_Cell>? _cells;
  List<int> _roots = const [];
  int _rootCount = 1;
  Size? _builtSize;
  bool _computing = false;
  bool _failed = false;
  int _token = 0;
  VoronoiRequest? _request;
  final Set<int> _pending = {};
  final _labels = _Labels();
  bool _revealScheduled = false;
  String? _selectedPath;

  @override
  void initState() {
    super.initState();
    _selectedPath = widget.initialSelectedPath;
    _transform.addListener(_scheduleReveal);
    _zoomCtl = AnimationController(vsync: this, duration: kMotionGraphZoom)
      ..addListener(() {
        final anim = _zoomAnim;
        if (anim != null) _transform.value = anim.value;
      });
  }

  @override
  void dispose() {
    _zoomCtl.dispose();
    _labels.clear();
    _transform.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant VoronoiView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSelectedPath != widget.initialSelectedPath) {
      _selectedPath = widget.initialSelectedPath;
    }
    if (widget.indexRevision != oldWidget.indexRevision ||
        !identical(widget.communities, oldWidget.communities)) {
      _token++;
      _pending.clear();
      _cells = null;
      _computing = false;
      _failed = false;
    }
  }

  /// Computes only root geometry on an isolate, guarded by the revision token.
  void _ensureCells(Size viewport) {
    final communities = widget.communities;
    if (communities == null || _computing || _failed) return;
    if (_cells != null && _builtSize == viewport) return;
    final req = buildVoronoiRequest(
      widget.index,
      communities,
      viewport.width,
      viewport.height,
    );
    _computing = true;
    _pending.clear();
    final token = ++_token;
    (widget.computeLayout?.call(req) ?? compute(computeVoronoiTreemap, req)).then(
      (result) {
        if (!mounted || token != _token) return;
        setState(() {
          _computing = false;
          _apply(req, result, viewport);
        });
      },
      onError: (Object error, StackTrace stack) {
        if (!mounted || token != _token) return;
        // Stop here: clearing only _computing would respawn the layout on the
        // next build, forever, behind the spinner.
        setState(() {
          _computing = false;
          _failed = true;
        });
        FlutterError.reportError(
          FlutterErrorDetails(exception: error, stack: stack),
        );
      },
    );
  }

  void _apply(VoronoiRequest req, VoronoiResult result, Size viewport) {
    final cells = <_Cell>[
      for (var i = 0; i < req.ids.length; i++)
        _Cell(
          id: req.ids[i],
          label: req.labels[i],
          parent: req.parent[i],
          depth: req.depth[i],
          colorSlot: req.colorSlot[i],
          count: req.weight[i].round(),
          pts: [
            for (
              var v = result.cellStart[i];
              v < result.cellStart[i + 1];
              v += 2
            )
              Offset(result.verts[v], result.verts[v + 1]),
          ],
        ),
    ];
    final roots = <int>[];
    for (var i = 0; i < cells.length; i++) {
      if (cells[i].parent == -1) {
        if (cells[i].pts.length >= 3) roots.add(i);
      } else {
        cells[cells[i].parent].children.add(i);
      }
    }
    _request = req;
    _cells = cells;
    _roots = roots;
    _rootCount = math.max(1, widget.communities!.clusterOrder.length);
    // An index refresh at the same size keeps the user's zoom.
    if (_builtSize != viewport) _transform.value = Matrix4.identity();
    _builtSize = viewport;
    _scheduleReveal();
  }

  void _scheduleReveal() {
    if (_revealScheduled) return;
    _revealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealScheduled = false;
      if (mounted) _revealChildren();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _revealChildren() {
    final cells = _cells;
    final req = _request;
    if (cells == null || req == null) return;
    final scale = _transform.value.getMaxScaleOnAxis();
    final matrix = _transform.value;
    final visible = Rect.fromLTWH(
      -matrix.storage[12] / scale,
      -matrix.storage[13] / scale,
      _builtSize!.width / scale,
      _builtSize!.height / scale,
    );
    void visit(int i) {
      final cell = cells[i];
      if (!cell.bbox.overlaps(visible) ||
          cell.children.isEmpty ||
          cell.area * scale * scale <= kRevealPx * kRevealPx) {
        return;
      }
      if (cell.ready) {
        for (final child in cell.children) {
          visit(child);
        }
        return;
      }
      if (!_pending.add(i)) return;
      final token = _token;
      final request = voronoiChildrenRequest(req, i, [
        for (final p in cell.pts) (p.dx, p.dy),
      ]);
      compute(computeVoronoiTreemap, request).then(
        (result) {
          if (!mounted || token != _token) return;
          setState(() {
            _pending.remove(i);
            final updated = List<_Cell>.of(_cells!);
            for (final child in cell.children) {
              final old = updated[child];
              updated[child] = _Cell(
                id: old.id,
                label: old.label,
                parent: old.parent,
                depth: old.depth,
                colorSlot: old.colorSlot,
                count: old.count,
                pts: [
                  for (
                    var v = result.cellStart[child];
                    v < result.cellStart[child + 1];
                    v += 2
                  )
                    Offset(result.verts[v], result.verts[v + 1]),
                ],
              )..children.addAll(old.children);
            }
            cell.ready = true;
            _cells = updated;
          });
          _scheduleReveal();
        },
        onError: (Object error, StackTrace stack) {
          if (!mounted || token != _token) return;
          _pending.remove(i);
          FlutterError.reportError(
            FlutterErrorDetails(exception: error, stack: stack),
          );
        },
      );
    }

    for (final root in _roots) {
      visit(root);
    }
  }

  void _onTap(Offset point, Size viewport) {
    final cells = _cells;
    if (cells == null) return;
    final scale = _transform.value.getMaxScaleOnAxis();
    // Descend from the root to the deepest currently-visible cell under the tap.
    _Cell? hit;
    var level = _roots;
    while (true) {
      _Cell? found;
      for (final i in level) {
        if (cells[i].bbox.contains(point) &&
            _containsPoint(cells[i].pts, point)) {
          found = cells[i];
          break;
        }
      }
      if (found == null) break;
      hit = found;
      if (!_isOpen(found, scale)) break;
      level = found.children;
    }
    if (hit == null) {
      _select(null);
    } else {
      _selectCell(hit, viewport);
    }
  }

  /// What a tap (or screen-reader activation) on [cell] does: overflow
  /// cells open their notes, cluster cells zoom in to reveal their notes,
  /// note cells are selected and show the shared bar.
  void _selectCell(_Cell cell, Size viewport) {
    final more = _request?.morePaths[_cells!.indexOf(cell)];
    if (more != null) {
      widget.onOpenNotes?.call(more);
    } else if (cell.children.isNotEmpty) {
      _animateTo(viewport, cell.bbox);
    } else {
      _select(cell.id);
    }
  }

  String _name(String label) =>
      widget.clusterNames[label] ?? prettyGraphLabel(label);

  _Cell _rootOf(List<_Cell> cells, _Cell cell) {
    var root = cell;
    while (root.parent >= 0) {
      root = cells[root.parent];
    }
    return root;
  }

  /// The top-level cluster of [cell] when it can be renamed, else null.
  _Cell? _renamableRoot(List<_Cell> cells, _Cell cell) {
    if (widget.onRenameCluster == null) return null;
    final root = _rootOf(cells, cell);
    if (widget.index.notesByPath.containsKey(root.id) ||
        root.label == kUncategorizedLabel) {
      return null;
    }
    return root;
  }

  /// Prompts for a new display name for a cluster and persists it.
  Future<void> _renameCluster(String label) async {
    // No controller: disposing one right after pop throws during the
    // dialog's exit animation.
    var text = _name(label);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Rename group "${_name(label)}"'),
        content: Semantics(
          label: 'Name',
          child: TextFormField(
            key: const Key('voronoi-rename-field'),
            initialValue: text,
            decoration: const InputDecoration(
              border: kFieldBorder,
              helperText: 'Leave empty to restore the automatic name',
              helperMaxLines: 2,
            ),
            autofocus: true,
            onChanged: (value) => text = value,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('voronoi-rename-save'),
            onPressed: () => Navigator.of(context).pop(text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    final rename = widget.onRenameCluster;
    if (result == null || rename == null || !mounted) return;
    await guarded(context, 'rename the group', () async {
      await rename(label, result);
      return true;
    });
  }

  void _select(String? path) {
    if (_selectedPath == path) return;
    setState(() => _selectedPath = path);
    widget.onSelectionChanged?.call(path);
  }

  /// Animates the view to frame [target] (canvas coords), zooming far enough
  /// in that the target cell opens into its children.
  void _animateTo(Size viewport, Rect target) {
    final fit = math.min(
      viewport.width / target.width,
      viewport.height / target.height,
    );
    final scale = (fit * 0.9).clamp(1.0, 8.0);
    final end = Matrix4.identity()
      ..translateByDouble(
        viewport.width / 2 - target.center.dx * scale,
        viewport.height / 2 - target.center.dy * scale,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, scale, 1);
    _zoomAnim = Matrix4Tween(
      begin: _transform.value.clone(),
      end: end,
    ).animate(CurvedAnimation(parent: _zoomCtl, curve: kEasingStandard));
    _zoomCtl.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (widget.communities == null) {
      return const AppEmptyState(
        icon: AppIcons.graph,
        title: 'Finding groups…',
        hint: '',
        loading: true,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        _ensureCells(viewport);
        final cells = _cells;
        if (_failed) {
          return AppEmptyState.error(
            title: 'The map could not be drawn',
            hint: 'Try again. If it keeps failing, use another graph view.',
            primaryAction: FilledButton(
              key: const Key('voronoi-retry'),
              onPressed: () => setState(() => _failed = false),
              child: const Text('Retry'),
            ),
          );
        }
        if (cells == null) {
          return const Center(child: LoadingIndicator());
        }
        if (_roots.isEmpty) {
          return const AppEmptyState(
            icon: AppIcons.graph,
            title: 'Nothing to map yet',
            hint: 'Groups appear here once pages share tags.',
          );
        }
        return Stack(
          children: [
            InteractiveViewer(
              transformationController: _transform,
              constrained: false,
              minScale: 0.5,
              maxScale: 8,
              boundaryMargin: const EdgeInsets.all(80),
              child: GestureDetector(
                // The painter names each page; a tap without a place is no button.
                excludeFromSemantics: true,
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) => _onTap(details.localPosition, viewport),
                child: CustomPaint(
                  size: viewport,
                  painter: _VoronoiPainter(
                    cells: cells,
                    roots: _roots,
                    rootCount: _rootCount,
                    colorScheme: scheme,
                    fontFamily: Theme.of(
                      context,
                    ).textTheme.labelSmall?.fontFamily,
                    viewport: viewport,
                    transform: _transform,
                    selectedPath: _selectedPath,
                    clusterNames: widget.clusterNames,
                    lensFills: widget.lensFills,
                    kept: _labels,
                    onActivate: (cell) => _selectCell(cell, viewport),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton.filledTonal(
                key: const Key('voronoi-fit'),
                tooltip: 'Fit map',
                onPressed: () => _animateTo(
                  viewport,
                  Offset.zero & (_builtSize ?? viewport),
                ),
                icon: const Icon(Icons.fit_screen),
              ),
            ),
            if (_selectedPath case final selectedPath?)
              if (cells.where((cell) => cell.id == selectedPath).firstOrNull
                  case final selected?)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Material(
                    color: scheme.surfaceContainerLow,
                    elevation: kElevation2,
                    child: ListTile(
                      dense: true,
                      leading: const Icon(Icons.description_outlined),
                      title: Text(
                        widget.index.notesByPath[selected.id]?.title ??
                            _name(selected.label),
                        maxLines: 1,
                      ),
                      subtitle: Text(
                        widget.index.notesByPath.containsKey(selected.id)
                            ? 'In group ${_name(_rootOf(cells, selected).label)}'
                            : '${selected.count} ${selected.count == 1 ? 'page' : 'pages'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // A tap on a cluster zooms in, so only notes get
                          // selected: the pencil renames the selected cell's
                          // top-level cluster.
                          if (_renamableRoot(cells, selected) case final root?)
                            IconButton(
                              key: const Key('voronoi-rename'),
                              tooltip: 'Rename group ${_name(root.label)}',
                              icon: const Icon(AppIcons.edit),
                              onPressed: () => _renameCluster(root.label),
                            ),
                          FilledButton.tonalIcon(
                            key: const Key('voronoi-open'),
                            onPressed: () => widget.onOpenPath(selected.id),
                            icon: const Icon(Icons.open_in_new),
                            label: const Text('Open'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
          ],
        );
      },
    );
  }
}

/// The laid-out labels of the map. Laying out text is the slow part of a
/// frame, so a label is kept until its cell, name, colour or the zoom step
/// changes; null is a label that does not fit.
class _Labels {
  final _kept = <(String, _Cell), TextPainter?>{};
  Object? _key;

  /// Within a step a label is drawn up to 5% larger or smaller than asked.
  static double stepOf(double scale) =>
      math.pow(1.05, (math.log(scale) / math.log(1.05)).round()).toDouble();

  void use(Object key) {
    if (key == _key) return;
    clear();
    _key = key;
  }

  TextPainter? of(String part, _Cell cell, TextPainter? Function() make) =>
      _kept.putIfAbsent((part, cell), make);

  void clear() {
    for (final painter in _kept.values) {
      painter?.dispose();
    }
    _kept.clear();
    _key = null;
  }
}

class _VoronoiPainter extends CustomPainter {
  _VoronoiPainter({
    required this.cells,
    required this.roots,
    required this.rootCount,
    required this.colorScheme,
    required this.fontFamily,
    required this.viewport,
    required this.transform,
    required this.selectedPath,
    required this.onActivate,
    required this.clusterNames,
    required this.lensFills,
    required this.kept,
  }) : super(repaint: transform);

  final _Labels kept;

  final List<_Cell> cells;
  final List<int> roots;
  final int rootCount;
  final String? fontFamily;
  final ColorScheme colorScheme;
  final Size viewport;

  /// Live view transform (also the repaint signal) — read each frame for the
  /// per-cell reveal test, constant-size labels, and culling.
  final TransformationController transform;
  final String? selectedPath;
  final Map<String, String> clusterNames;
  final Map<String, Color> lensFills;

  /// What tapping (or activating via a screen reader) a cell does. The state
  /// handles selection and overflow cells; the painter only reports the cell.
  final void Function(_Cell cell) onActivate;

  /// Visible region in canvas coords (translate+scale only, no rotation).
  Rect _cullRect(double scale) {
    final m = transform.value;
    if (scale <= 0) return Rect.largest;
    final tx = m.storage[12], ty = m.storage[13];
    return Rect.fromLTRB(
      (0 - tx) / scale,
      (0 - ty) / scale,
      (viewport.width - tx) / scale,
      (viewport.height - ty) / scale,
    ).inflate(40);
  }

  String _name(String label) => clusterNames[label] ?? prettyGraphLabel(label);

  /// The root cell's label of [cell]'s tree.
  String _rootLabel(_Cell cell) {
    var c = cell;
    while (c.depth > 0 && c.parent >= 0) {
      c = cells[c.parent];
    }
    return c.label;
  }

  Color fillFor(_Cell cell, int siblingIndex) => territoryCellFill(
    base:
        lensFills[_rootLabel(cell)] ??
        colorForSlot(cell.colorSlot, rootCount, colorScheme),
    depth: cell.depth,
    oddSibling: siblingIndex.isOdd,
    scheme: colorScheme,
  );

  @override
  void paint(Canvas canvas, Size size) {
    final scale = transform.value.getMaxScaleOnAxis();
    final cull = _cullRect(scale);
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..color = colorScheme.surface
      ..strokeWidth = 1.2 / scale;
    final labels = <(_Cell, int)>[]; // cell + sibling index, drawn last
    // Open clusters show their tags; their own name is drawn over them like a
    // region name on a map, or it vanished at normal zoom.
    final regions = <_Cell>[];

    void draw(int index, int siblingIndex) {
      final cell = cells[index];
      if (!cell.bbox.overlaps(cull)) return;
      if (_isOpen(cell, scale)) {
        var child = 0;
        for (final c in cell.children) {
          draw(c, child++);
        }
        if (cell.depth == 0) regions.add(cell);
        // Parent outline on top of its children, heavier for higher levels.
        canvas.drawPath(
          cell.path,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = colorScheme.surface
            ..strokeWidth = (3.0 - cell.depth) * 1.2 / scale,
        );
        return;
      }
      canvas.drawPath(
        cell.path,
        Paint()
          ..color = cell.children.isNotEmpty && !cell.ready
              ? Color.lerp(
                  fillFor(cell, siblingIndex),
                  colorScheme.surface,
                  0.5,
                )!
              : fillFor(cell, siblingIndex),
      );
      canvas.drawPath(cell.path, border);
      if (cell.id == selectedPath) {
        canvas.drawPath(
          cell.path,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = colorScheme.primary
            ..strokeWidth = 3 / scale,
        );
      }
      labels.add((cell, siblingIndex));
    }

    var sibling = 0;
    for (final r in roots) {
      draw(r, sibling++);
    }

    final step = _Labels.stepOf(scale);
    kept.use((
      identityHashCode(cells),
      step,
      colorScheme.onSurface,
      colorScheme.surface,
      Object.hashAllUnordered([
        for (final e in clusterNames.entries) Object.hash(e.key, e.value),
      ]),
    ));
    // The name of a topic lies over its pages: their names keep clear of it.
    final over = <_Cell, Rect>{};
    for (final cell in regions) {
      final tp = kept.of('region', cell, () => _regionLabel(cell, step));
      if (tp == null) continue;
      over[cell] = Rect.fromCenter(
        center: cell.centroid,
        width: tp.width,
        height: tp.height,
      );
    }
    for (final (cell, _) in labels) {
      final tp = kept.of('name', cell, () => _nameLabel(cell, step));
      if (tp == null) continue;
      // Center on the centroid, but keep the text inside the cell bounds so
      // it never crosses a border into a neighbor.
      final inner = cell.bbox.deflate(4 / scale);
      final wanted = cell.centroid - Offset(tp.width / 2, tp.height / 2);
      final at = clearOfNames(
        Offset(
          wanted.dx.clamp(
            inner.left,
            math.max(inner.left, inner.right - tp.width),
          ),
          wanted.dy.clamp(
            inner.top,
            math.max(inner.top, inner.bottom - tp.height),
          ),
        ),
        tp.size,
        cell.pts,
        over.values,
      );
      if (at != null) tp.paint(canvas, at);
    }

    for (final MapEntry(key: cell, value: rect) in over.entries) {
      kept.of('region', cell, () => null)?.paint(canvas, rect.topLeft);
    }
  }

  /// The name (and count) of a closed cell; null when it does not fit.
  TextPainter? _nameLabel(_Cell cell, double scale) {
    final spec = graphLabelSpec(
      Size(cell.bbox.width * scale, cell.bbox.height * scale),
    );
    if (spec == null) return null;
    final hasCount = cell.children.isNotEmpty;
    final name = hasCount ? _name(cell.label) : cell.label;
    final nameSize = spec.fontSize / scale;
    final tp = TextPainter(
      text: TextSpan(
        text: name,
        style: TextStyle(
          fontFamily: fontFamily,
          color: colorScheme.onSurface,
          fontSize: nameSize,
          height: 1.2,
          fontWeight: switch (cell.depth) {
            0 => FontWeight.w600,
            1 => FontWeight.w500,
            _ => FontWeight.w400,
          },
        ),
        children: [
          if (hasCount && spec.showCount)
            TextSpan(
              text: '\n${cell.count}',
              style: TextStyle(
                color: colorScheme.onSurface.withValues(
                  alpha: kGraphCountAlpha,
                ),
                fontSize: nameSize * kGraphCountScale,
                fontWeight: FontWeight.w500,
              ),
            ),
        ],
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: spec.maxLines + (hasCount && spec.showCount ? 1 : 0),
      ellipsis: '…',
    );
    if (!layoutWholeWords(tp, cell.bbox.width * 0.85) ||
        tp.height > cell.bbox.height * 0.9) {
      tp.dispose();
      return null;
    }
    return tp;
  }

  /// The name over an open cluster; null when it does not fit.
  TextPainter? _regionLabel(_Cell cell, double scale) {
    final fontSize = (math.min(cell.bbox.width, cell.bbox.height) * scale / 7)
        .clamp(14.0, 34.0);
    final tp = TextPainter(
      text: TextSpan(
        text: _name(cell.label),
        style: TextStyle(
          fontFamily: fontFamily,
          color: colorScheme.onSurface.withValues(alpha: 0.55),
          fontSize: fontSize / scale,
          fontWeight: FontWeight.w700,
          height: 1.1,
          shadows: [Shadow(color: colorScheme.surface, blurRadius: 6 / scale)],
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
    );
    if (!layoutWholeWords(tp, cell.bbox.width * 0.8) ||
        tp.height > cell.bbox.height * 0.5) {
      tp.dispose();
      return null;
    }
    return tp;
  }

  /// Exposes exactly the cells [paint] currently draws as leaves — the same
  /// cells [_VoronoiViewState._onTap] would resolve a tap to — as semantics
  /// nodes a screen reader can activate. Descends into a cell's children
  /// only when [_isOpen] says they're revealed at the last-built [scale];
  /// cells folded inside a collapsed parent get no node, since a sighted tap
  /// can't reach them either.
  ///
  /// Unlike [paint], this isn't driven by `repaint: transform` — semantics
  /// rebuilds only follow widget rebuilds ([shouldRebuildSemantics]), so the
  /// tree reflects the scale as of the last frame Flutter rebuilt this
  /// widget, not every zoom tick. Cheap to live with: the reveal threshold
  /// is coarse, and a screen reader user's next interaction re-triggers a
  /// build anyway.
  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) {
    final scale = transform.value.getMaxScaleOnAxis();
    final result = <CustomPainterSemantics>[];

    void visit(int index) {
      final cell = cells[index];
      if (_isOpen(cell, scale)) {
        if (cell.depth == 0) {
          result.add(
            CustomPainterSemantics(
              rect: cell.bbox,
              properties: SemanticsProperties(
                label: '${_name(cell.label)} group',
                textDirection: TextDirection.ltr,
                header: true,
              ),
            ),
          );
        }
        for (final c in cell.children) {
          visit(c);
        }
        return;
      }
      final hasChildren = cell.children.isNotEmpty;
      final label = hasChildren
          ? '${_name(cell.label)}, ${cell.count} pages'
          : cell.label;
      result.add(
        CustomPainterSemantics(
          rect: cell.bbox,
          properties: SemanticsProperties(
            label: label,
            textDirection: TextDirection.ltr,
            button: true,
            onTap: () => onActivate(cell),
          ),
        ),
      );
    }

    for (final r in roots) {
      visit(r);
    }
    return result;
  };

  @override
  bool shouldRepaint(covariant _VoronoiPainter oldDelegate) =>
      oldDelegate.cells != cells ||
      oldDelegate.selectedPath != selectedPath ||
      oldDelegate.rootCount != rootCount ||
      oldDelegate.colorScheme != colorScheme ||
      oldDelegate.clusterNames != clusterNames ||
      !mapEquals(oldDelegate.lensFills, lensFills);

  @override
  bool shouldRebuildSemantics(covariant _VoronoiPainter oldDelegate) =>
      oldDelegate.cells != cells || oldDelegate.roots != roots;
}

/// Where a page name of [size], wanted [at], goes in its [cell] without lying
/// under one of the topic [names]: the nearest free place above, below or
/// beside it. Null when there is none; zooming in brings the name back.
Offset? clearOfNames(
  Offset at,
  Size size,
  List<Offset> cell,
  Iterable<Rect> names,
) {
  bool free(Offset p) => !names.any((p & size).overlaps);
  if (free(at)) return at;
  Offset? best;
  for (final name in names) {
    if (!name.overlaps(at & size)) continue;
    for (final p in [
      Offset(at.dx, name.top - size.height),
      Offset(at.dx, name.bottom),
      Offset(name.left - size.width, at.dy),
      Offset(name.right, at.dy),
    ]) {
      final box = p & size;
      final inside = [
        box.topLeft,
        box.topRight,
        box.bottomLeft,
        box.bottomRight,
      ].every((corner) => _containsPoint(cell, corner));
      if (!inside || !free(p)) continue;
      if (best == null || (p - at).distance < (best - at).distance) best = p;
    }
  }
  return best;
}

/// Lays [painter] out in [maxWidth] without breaking a word: a word that is
/// too wide makes the text smaller, down to 60%. False when that is not enough;
/// the label is left out then, and zooming in brings it back.
bool layoutWholeWords(TextPainter painter, double maxWidth) {
  painter.layout(maxWidth: maxWidth);
  // Measured without the ellipsis: with it, a broken word counts as fitting.
  final free = TextPainter(
    text: painter.text,
    textDirection: painter.textDirection,
  )..layout();
  final widest = free.minIntrinsicWidth;
  free.dispose();
  if (widest <= maxWidth) return true;
  final fit = maxWidth / widest * 0.99;
  if (fit < 0.6) return false;
  painter
    ..textScaler = TextScaler.linear(fit)
    ..layout(maxWidth: maxWidth);
  return true;
}
