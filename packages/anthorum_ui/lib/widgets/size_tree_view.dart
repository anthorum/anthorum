import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show SizeNode, SizeTree, layoutTreeIds, sizeInWords;

import '../ds/snack.dart';
import '../graph.dart';
import '../ds/app_icons.dart';
import '../ds/constants.dart';
import '../ds/app_section.dart';
import '../ds/library_toolbar.dart';

/// Height of the drawing in a [SizeTreeView].
const sizeTreeHeight = 380.0;

/// Children an open folder shows first; "N more" adds as many again.
const sizeTreeStep = 12;

/// Flagged things listed first; "Show more" adds [_listStep].
const _listFirst = 40, _listStep = 200;

/// Node id prefix, so the root has an id too.
const _id = 'size:';

/// The word for a flag, the same in the drawing, the chips and the list.
String sizeFlagLabel(String flag) => switch (flag) {
  'trash' => 'Trash',
  'cache' => 'Cache',
  'build' => 'Build files',
  'duplicate' => 'Duplicate',
  'unused' => 'Unused',
  'testOnly' => 'Only tests use it',
  _ => flag,
};

Color sizeFlagColor(String flag, ColorScheme scheme) => switch (flag) {
  'trash' || 'unused' => scheme.error,
  'cache' || 'testOnly' => warningColor(scheme),
  'build' => scheme.tertiary,
  _ => scheme.primary,
};

/// [size] with its unit in plain words: `3.8 GB`, `120 lines`.
String sizeAmount(int size, String unit) => unit == 'bytes'
    ? sizeInWords(size)
    : '${_grouped(size)} ${size == 1 && unit.endsWith('s') ? unit.substring(0, unit.length - 1) : unit}';

String _grouped(int n) =>
    '$n'.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

/// One node that is drawn: its [id], the [path] below the root and what it is.
typedef SizeRow = ({String id, String path, SizeNode node, String? parent});

/// What of a [SizeTree] is open, and the rows that follow from it. Only open
/// folders are walked, so a tree of 20,000 nodes costs what it shows.
class SizeTreeState {
  SizeTreeState(this.tree) {
    _flaggedBelow(tree.root);
    open.add(_id);
  }

  final SizeTree tree;
  final open = <String>{};
  final _shown = <String, int>{};
  final _flagged = Map<SizeNode, int>.identity();

  int _flaggedBelow(SizeNode node) {
    var sum = 0;
    for (final c in node.children) {
      sum += c.flag != null ? c.size : _flaggedBelow(c);
    }
    // Inside a flagged folder nothing is counted again.
    return _flagged[node] = sum;
  }

  /// How much below [node] is flagged, itself not included.
  int flaggedIn(SizeNode node) => _flagged[node] ?? 0;

  bool opens(SizeNode node) => node.children.isNotEmpty;

  void toggle(String id) => open.remove(id) || open.add(id);

  void showMore(String id) => _shown[id] = _limit(id) + sizeTreeStep;

  int _limit(String id) => _shown[id] ?? sizeTreeStep;

  /// Opens every folder on the way to [path] and makes room for it.
  /// Returns its id.
  String reveal(String path) {
    var node = tree.root, id = _id, at = '';
    var rest = path;
    while (rest.isNotEmpty) {
      open.add(id);
      // A name can hold a slash (a declaration), so match, don't split.
      final next = _sorted(node).indexed
          .where((c) => rest == c.$2.name || rest.startsWith('${c.$2.name}/'))
          .firstOrNull;
      if (next == null) break;
      final (index, child) = next;
      if (index >= _limit(id)) _shown[id] = index + 1;
      at = at.isEmpty ? child.name : '$at/${child.name}';
      id = _childId(id, node, child, index);
      node = child;
      rest = rest.length == child.name.length
          ? ''
          : rest.substring(child.name.length + 1);
    }
    return id;
  }

  static List<SizeNode> _sorted(SizeNode node) =>
      [...node.children]..sort((a, b) {
        // "N more" is a sum, not a thing: always last.
        if ((a.kind == 'rest') != (b.kind == 'rest')) {
          return a.kind == 'rest' ? 1 : -1;
        }
        return a.size != b.size
            ? b.size.compareTo(a.size)
            : a.name.compareTo(b.name);
      });

  /// Two declarations of one file can share a name; the later gets a number.
  static String _childId(
    String parent,
    SizeNode node,
    SizeNode child,
    int index,
  ) {
    final same = node.children.where((c) => c.name == child.name).length > 1;
    return '$parent/${child.name}${same ? '#$index' : ''}';
  }

  /// The open part, parents before children. What a folder leaves out is one
  /// node of kind `rest`.
  List<SizeRow> rows() {
    final out = <SizeRow>[];
    void add(SizeNode node, String id, String path, String? parent) {
      out.add((id: id, path: path, node: node, parent: parent));
      if (!open.contains(id)) return;
      final children = _sorted(node);
      final limit = _limit(id);
      var restSize = 0, restCount = 0;
      for (final (i, c) in children.indexed) {
        if (c.kind == 'rest') {
          restSize += c.size;
          restCount += int.tryParse(c.name.split(' ').first) ?? 1;
        } else if (i < limit) {
          add(
            c,
            _childId(id, node, c, i),
            path.isEmpty ? c.name : '$path/${c.name}',
            id,
          );
        } else {
          restSize += c.size;
          restCount++;
        }
      }
      if (restCount > 0) {
        out.add((
          id: '$id/\u0000rest',
          path: path,
          node: SizeNode('${_grouped(restCount)} more', 'rest', restSize),
          parent: id,
        ));
      }
    }

    add(tree.root, _id, '', null);
    return out;
  }

  /// Whether "N more" below [parent] has something left to show; what a scan
  /// already summed up has not.
  bool hasMore(String parent, SizeNode node) =>
      node.children.where((c) => c.kind != 'rest').length > _limit(parent);
}

/// The open part of a tree as a graph for the app's [GraphView]: a folder is
/// linked to what is in it, and every title says the size and the flag.
NoteGraph sizeTreeGraph(SizeTreeState state) {
  final rows = state.rows();
  return NoteGraph(
    nodes: [
      for (final r in rows)
        GraphNode(
          path: r.id,
          title: [
            r.node.name,
            sizeAmount(r.node.size, state.tree.unit),
            if (r.node.flag != null) sizeFlagLabel(r.node.flag!),
          ].join(' · '),
          // Folders and flagged things always show their name; the other
          // files when they are near the selection.
          kind: state.opens(r.node) || r.node.flag != null
              ? GraphNodeKind.work
              : GraphNodeKind.note,
        ),
    ],
    edges: [
      for (final r in rows)
        if (r.parent != null)
          GraphEdge(from: r.id, to: r.parent!, kind: GraphEdgeKind.partOf),
    ],
  );
}

/// A tree of sizes, drawn as the family tree is laid out or as a graph, with
/// what is flagged in colour and in words, and listed below. It has no scroll
/// view of its own: put it in a page that scrolls.
class SizeTreeView extends StatefulWidget {
  const SizeTreeView({super.key, required this.tree, this.onOpen, this.action});

  final SizeTree tree;

  /// Opens a node outside this view: the code on GitHub, the folder in
  /// Finder. Null shows no Open button. [String] is the path below the root.
  final void Function(String path, SizeNode node)? onOpen;

  /// One more control at the end of the row with the Tree / Graph switch.
  final Widget? action;

  @override
  State<SizeTreeView> createState() => _SizeTreeViewState();
}

class _SizeTreeViewState extends State<SizeTreeView> {
  late SizeTreeState _state = SizeTreeState(widget.tree);
  late var _flagged = widget.tree.flagged;
  final _camera = TransformationController();
  final _canvasKey = GlobalKey();
  bool _graph = false;
  bool _placed = false;
  String? _selected;
  String? _flag;
  int _listed = _listFirst;

  @override
  void didUpdateWidget(SizeTreeView old) {
    super.didUpdateWidget(old);
    if (identical(old.tree, widget.tree)) return;
    _state = SizeTreeState(widget.tree);
    _flagged = widget.tree.flagged;
    _placed = false;
    _selected = _flag = null;
    _listed = _listFirst;
  }

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  String _amount(int size) => sizeAmount(size, widget.tree.unit);

  /// Runs [change] and keeps the box [id] where it was on the screen.
  void _change(String id, double scale, VoidCallback change) {
    final before = _SizeTreeLayout(_state.rows(), scale).at[id];
    setState(change);
    final after = _SizeTreeLayout(_state.rows(), scale).at[id];
    if (before == null || after == null) return;
    final moved = before - after;
    _camera.value = _camera.value.clone()
      ..translateByDouble(moved.dx, moved.dy, 0, 1);
  }

  void _tap(SizeRow row, double scale) => _change(row.id, scale, () {
    if (row.node.kind == 'rest') {
      _state.showMore(row.parent!);
      return;
    }
    _selected = row.id;
    if (_state.opens(row.node)) _state.toggle(row.id);
  });

  void _reveal(String path, double scale) {
    setState(() => _selected = _state.reveal(path));
    final at = _SizeTreeLayout(_state.rows(), scale).at[_selected];
    final box = _canvasKey.currentContext;
    if (box == null) return;
    if (at != null) {
      _placed = true;
      // In the middle, so what it is part of shows above it.
      _center(at, scale, box.size!.width, top: sizeTreeHeight / 2 - 32 * scale);
    }
    Scrollable.ensureVisible(box, duration: kMotionStatus);
  }

  /// Puts the box at [at] in the middle of the width, [top] from the top.
  void _center(
    Offset at,
    double scale,
    double width, {
    double top = kSpace24,
  }) => _camera.value = Matrix4.translationValues(
    width / 2 - at.dx - _SizeTreeLayout.boxWidth * scale / 2,
    top - at.dy,
    0,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final rows = _state.rows();
    final selected = rows.where((r) => r.id == _selected).firstOrNull;
    final root = widget.tree.root;
    final flagged = _state.flaggedIn(root);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_amount(root.size), style: theme.textTheme.titleMedium),
                  Text(
                    flagged == 0
                        ? 'Nothing highlighted'
                        : '${_amount(flagged)} highlighted',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            SegmentedButton<bool>(
              key: const Key('size-tree-switch'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: false,
                  icon: Icon(Icons.account_tree_outlined),
                  tooltip: 'Tree',
                ),
                ButtonSegment(
                  value: true,
                  icon: Icon(Icons.hub_outlined),
                  tooltip: 'Graph',
                ),
              ],
              selected: {_graph},
              onSelectionChanged: (v) => setState(() => _graph = v.first),
            ),
            ?widget.action,
          ],
        ),
        const SizedBox(height: kSpace8),
        SizedBox(
          key: _canvasKey,
          height: sizeTreeHeight,
          child: ClipRRect(
            borderRadius: const BorderRadius.all(
              Radius.circular(kRadiusMedium),
            ),
            child: ColoredBox(
              color: theme.colorScheme.surfaceContainerLow,
              child: _graph
                  ? _graphView(theme.colorScheme, rows, scale)
                  : _treeView(theme, rows, scale),
            ),
          ),
        ),
        if (selected != null && !_graph) _details(selected),
        ..._list(theme, scale),
      ],
    );
  }

  Widget _graphView(ColorScheme scheme, List<SizeRow> rows, double scale) =>
      GraphView(
        key: const Key('size-graph'),
        graph: sizeTreeGraph(_state),
        currentPath: null,
        initialSelectedPath: _selected,
        nodeColors: {
          for (final r in rows)
            if (r.node.flag != null) r.id: sizeFlagColor(r.node.flag!, scheme),
        },
        onOpenPath: (id) {
          final row = rows.where((r) => r.id == id).firstOrNull;
          if (row == null) return;
          if (row.node.kind == 'rest' || _state.opens(row.node)) {
            _tap(row, scale);
          } else if (widget.onOpen case final open?) {
            open(row.path, row.node);
          } else {
            showSnack(context, '${row.path}: ${_amount(row.node.size)}');
          }
        },
      );

  Widget _treeView(ThemeData theme, List<SizeRow> rows, double scale) {
    final layout = _SizeTreeLayout(rows, scale);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!_placed) {
          _placed = true;
          _center(layout.at[_id]!, scale, constraints.maxWidth);
        }
        return InteractiveViewer(
          transformationController: _camera,
          constrained: false,
          minScale: 0.2,
          maxScale: 2.5,
          boundaryMargin: const EdgeInsets.all(sizeTreeHeight),
          child: SizedBox(
            width: layout.size.width,
            height: layout.size.height,
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _SizeLines(
                      rows,
                      layout,
                      theme.colorScheme.outline,
                    ),
                  ),
                ),
                for (final row in rows)
                  Positioned(
                    left: layout.at[row.id]!.dx,
                    top: layout.at[row.id]!.dy,
                    width: layout.box.width,
                    height: layout.box.height,
                    child: _box(theme, row, scale, rows),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _box(ThemeData theme, SizeRow row, double scale, List<SizeRow> rows) {
    final scheme = theme.colorScheme;
    final node = row.node, flag = node.flag;
    final below = _state.flaggedIn(node);
    final more = node.kind == 'rest';
    final parent = more
        ? rows.where((r) => r.id == row.parent).firstOrNull
        : null;
    final canTap =
        !more || (parent != null && _state.hasMore(parent.id, parent.node));
    final color = flag == null ? null : sizeFlagColor(flag, scheme);
    return Material(
      key: ValueKey('size-box-${row.path}${more ? '/more' : ''}'),
      color: row.id == _selected
          ? scheme.primaryContainer
          : more
          ? scheme.surfaceContainerHigh
          : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(kRadiusSmall)),
        side: BorderSide(
          color: color ?? scheme.outlineVariant,
          width: color == null ? 1 : 2,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: canTap ? () => _tap(row, scale) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: kSpace8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (_state.opens(node))
                    Icon(
                      _state.open.contains(row.id)
                          ? AppIcons.folderOpen
                          : AppIcons.folder,
                      size: kIconInline,
                      semanticLabel: _state.open.contains(row.id)
                          ? 'Open'
                          : 'Closed',
                    ),
                  if (_state.opens(node)) const SizedBox(width: kSpace4),
                  Expanded(
                    child: Text(
                      node.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium,
                    ),
                  ),
                ],
              ),
              Text(
                _amount(node.size),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall,
              ),
              if (flag != null)
                Text(
                  sizeFlagLabel(flag),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(color: color),
                )
              else if (below > 0)
                Text(
                  '${_amount(below)} highlighted',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _details(SizeRow row) => ListTile(
    key: const Key('size-tree-selected'),
    contentPadding: EdgeInsets.zero,
    title: Text(row.path.isEmpty ? row.node.name : row.path),
    subtitle: Text(
      [
        _amount(row.node.size),
        if (row.node.flag != null) sizeFlagLabel(row.node.flag!),
        ?row.node.why,
      ].join(' · '),
    ),
    trailing: widget.onOpen == null
        ? null
        : TextButton(
            onPressed: () => widget.onOpen!(row.path, row.node),
            child: const Text('Open'),
          ),
  );

  List<Widget> _list(ThemeData theme, double scale) {
    if (_flagged.isEmpty) return const [];
    final sums = <String, int>{};
    for (final f in _flagged) {
      sums[f.node.flag!] = (sums[f.node.flag!] ?? 0) + f.node.size;
    }
    final flags = sums.keys.toList()
      ..sort((a, b) => sums[b]!.compareTo(sums[a]!));
    final shown = [
      for (final f in _flagged)
        if (_flag == null || f.node.flag == _flag) f,
    ];
    return [
      const AppSection(title: 'Highlighted, largest first', children: []),
      if (flags.length > 1)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            spacing: kSpace8,
            children: [
              for (final flag in flags)
                LibraryFilterChip(
                  key: ValueKey('size-flag-$flag'),
                  label: '${sizeFlagLabel(flag)} · ${_amount(sums[flag]!)}',
                  selected: _flag == flag,
                  onSelected: (on) => setState(() {
                    _flag = on ? flag : null;
                    _listed = _listFirst;
                  }),
                ),
            ],
          ),
        ),
      for (final f in shown.take(_listed))
        ListTile(
          key: ValueKey('size-flagged-${f.path}'),
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            _flagIcon(f.node.flag!),
            color: sizeFlagColor(f.node.flag!, theme.colorScheme),
          ),
          title: Text(f.path),
          subtitle: Text(
            [sizeFlagLabel(f.node.flag!), ?f.node.why].join(' · '),
          ),
          trailing: Text(_amount(f.node.size)),
          onTap: () => _reveal(f.path, scale),
        ),
      if (shown.length > _listed)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('size-flagged-more'),
            onPressed: () => setState(() => _listed += _listStep),
            child: Text('Show more (${shown.length - _listed})'),
          ),
        ),
    ];
  }
}

IconData _flagIcon(String flag) => switch (flag) {
  'trash' => AppIcons.delete,
  'cache' => Icons.cached,
  'build' => Icons.build_outlined,
  'duplicate' => Icons.content_copy,
  _ => Icons.code_off,
};

/// Where the boxes go: the layout of the family tree, a level per folder.
class _SizeTreeLayout {
  _SizeTreeLayout(List<SizeRow> rows, double scale)
    : box = Size(boxWidth * scale, 64 * scale) {
    final children = <String, List<String>>{};
    for (final r in rows) {
      if (r.parent != null) (children[r.parent!] ??= []).add(r.id);
    }
    final layout = layoutTreeIds(
      _id,
      {for (final e in children.entries) e.key: _middleOut(e.value)},
      leafGap: box.width + kSpace12,
      levelGap: box.height + 40,
    );
    var width = 0.0, height = 0.0;
    layout.positions.forEach((id, p) {
      at[id] = Offset(p.x, p.y);
      width = math.max(width, p.x + box.width);
      height = math.max(height, p.y + box.height);
    });
    size = Size(width + 32, height + 32);
  }

  static const boxWidth = 148.0;

  /// The largest child right under its folder, smaller ones to both sides, so
  /// a phone shows what matters without moving the drawing.
  static List<String> _middleOut(List<String> largestFirst) => [
    for (var i = largestFirst.length - 1; i > 0; i--)
      if (i.isEven) largestFirst[i],
    largestFirst.first,
    for (var i = 1; i < largestFirst.length; i += 2) largestFirst[i],
  ];

  final Size box;
  final at = <String, Offset>{};
  late final Size size;
}

class _SizeLines extends CustomPainter {
  _SizeLines(this.rows, this.layout, this.color);
  final List<SizeRow> rows;
  final _SizeTreeLayout layout;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke;
    for (final r in rows) {
      final from = layout.at[r.parent], to = layout.at[r.id];
      if (from == null || to == null) continue;
      final a = from + Offset(layout.box.width / 2, layout.box.height);
      final b = to + Offset(layout.box.width / 2, 0);
      final middle = (a.dy + b.dy) / 2;
      canvas.drawPath(
        Path()
          ..moveTo(a.dx, a.dy)
          ..lineTo(a.dx, middle)
          ..lineTo(b.dx, middle)
          ..lineTo(b.dx, b.dy),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_SizeLines old) => old.rows != rows || old.color != color;
}
