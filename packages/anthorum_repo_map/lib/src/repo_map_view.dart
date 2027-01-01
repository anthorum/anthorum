import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/graph.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/widgets/extension_error.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'repo_map_graph.dart';
import 'package:anthorum_ui/widgets/size_tree_view.dart';

/// Height of the area graph on the map page.
const repoMapGraphHeight = 420.0;

/// Files listed per area before "Show all".
const _filesPerArea = 40;

/// How the map is drawn: areas as a graph or in layers, or the code itself as
/// a tree of folders, files and declarations.
enum _Drawing { graph, layers, code }

/// One repository's map: what it is made of (areas by folder), how the areas
/// use each other, and the most imported files with their declarations.
/// Scoped to one repository, never the whole vault.
class RepoMapView extends StatefulWidget {
  const RepoMapView({
    super.key,
    required this.repo,
    required this.map,
    required this.onUpdate,
    required this.onOpenUrl,
    this.notes = const [],
    this.onOpenNote,
    this.named = const [],
    this.namedBy,
    this.cards = const {},
    this.now,
  });

  final GitHubRepoRef repo;

  /// Null until the repository has been mapped once.
  final RepoMap? map;

  /// Pins the latest commit and maps it; reports progress through [onStep].
  final Future<RepoMap> Function(void Function(String step) onStep) onUpdate;
  final void Function(String url) onOpenUrl;

  /// Notes about this repository (the clipped page, the project).
  final List<NoteRef> notes;
  final void Function(NoteRef note)? onOpenNote;

  /// Files of this repository that the note it was opened from names.
  final List<RepoFileMention> named;

  /// The note that names [named]; drawn in the graph, linked to its files.
  final NoteRef? namedBy;

  /// File path to the titles of the task cards that name it.
  final Map<String, List<String>> cards;

  /// The clock the map's age is counted from; tests set it.
  final DateTime Function()? now;

  @override
  State<RepoMapView> createState() => _RepoMapViewState();
}

class _RepoMapViewState extends State<RepoMapView> {
  late RepoMap? _map = widget.map;
  String? _step;
  String? _error;
  String? _selected;
  final _showAll = <String>{};

  /// Graph nodes opened in place: groups show their areas, areas their files.
  final _expanded = <String>{};

  _Drawing _drawing = _Drawing.graph;

  /// The code of [_map] as a tree; made when it is first shown.
  SizeTree? _code;

  /// Drawn from [_map] and [_expanded]; made again when one of them changes.
  NoteGraph? _graph;

  /// The screen [_graph] was made for.
  bool? _narrow;
  RepoLayers? _layers;
  Map<String, List<RepoFile>>? _files;

  @override
  void didUpdateWidget(RepoMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The notes and the named files are nodes of the graph.
    _graph = null;
  }

  /// The files of each area, the most imported first.
  Map<String, List<RepoFile>> _filesOf(RepoMap map) {
    final files = <String, List<RepoFile>>{};
    for (final f in map.files) {
      (files[f.area] ??= []).add(f);
    }
    for (final list in files.values) {
      list.sort(
        (a, b) => b.importedBy != a.importedBy
            ? b.importedBy.compareTo(a.importedBy)
            : a.path.compareTo(b.path),
      );
    }
    return files;
  }

  Future<void> _update() async {
    setState(() {
      _step = 'Starting';
      _error = null;
    });
    try {
      final map = await widget.onUpdate((step) {
        if (mounted) setState(() => _step = step);
      });
      if (mounted) {
        setState(() {
          _map = map;
          _code = null;
          _graph = null;
          _layers = null;
          _files = null;
        });
      }
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('map a repository', error, stack));
      if (mounted) setState(() => _error = extensionErrorText(error));
    } finally {
      if (mounted) setState(() => _step = null);
    }
  }

  /// How old the map is, in plain words; empty for a map with no date.
  String _age(RepoMap map) {
    final made = DateTime.tryParse(map.at ?? '');
    if (made == null) return '';
    final today = widget.now?.call() ?? DateTime.now();
    final days = DateTime.utc(
      today.year,
      today.month,
      today.day,
    ).difference(DateTime.utc(made.year, made.month, made.day)).inDays;
    return switch (days) {
      <= 0 => 'Updated today · ',
      1 => 'Updated yesterday · ',
      _ => 'Updated $days days ago · ',
    };
  }

  String _blob(RepoMap map, String path, [int? line]) =>
      '${widget.repo.url}/blob/${map.commit ?? 'HEAD'}/'
      '${path.split('/').map(Uri.encodeComponent).join('/')}'
      '${line == null ? '' : '#L$line'}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final map = _map;
    final busy = _step != null;
    final children = <Widget>[
      Wrap(
        spacing: kSpace8,
        runSpacing: kSpace4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FilledButton.tonalIcon(
            key: const Key('repo-map-update'),
            onPressed: busy ? null : _update,
            icon: busy
                ? const LoadingIndicator(size: kIconSmall, strokeWidth: 2)
                : const Icon(Icons.refresh),
            label: Text(
              busy
                  ? _step!
                  : map == null
                  ? 'Map this repository'
                  : 'Update to latest commit',
            ),
          ),
          TextButton.icon(
            key: const Key('repo-map-github'),
            onPressed: () => widget.onOpenUrl(
              map?.commit == null
                  ? widget.repo.url
                  : '${widget.repo.url}/tree/${map!.commit}',
            ),
            icon: const Icon(Icons.open_in_new),
            label: const Text('Open on GitHub'),
          ),
        ],
      ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(top: kSpace8),
          child: Text(
            'Could not map ${widget.repo.slug}. $_error',
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ),
      if (widget.named.isNotEmpty) ...[
        const SizedBox(height: kSpace12),
        Text(
          'Files this page names',
          key: const Key('repo-map-named'),
          style: theme.textTheme.titleSmall,
        ),
        for (final m in widget.named)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.insert_drive_file_outlined),
            title: Text(m.path),
            subtitle: _fileNote(map, m),
            onTap: () => widget.onOpenUrl(
              map == null
                  ? '${widget.repo.url}/blob/HEAD/'
                        '${m.path.split('/').map(Uri.encodeComponent).join('/')}'
                        '${m.line == null ? '' : '#L${m.line}'}'
                  : _blob(map, m.path, m.line),
            ),
          ),
      ],
      if (widget.notes.isNotEmpty) ...[
        const SizedBox(height: kSpace12),
        Text('Pages about it', style: theme.textTheme.titleSmall),
        Wrap(
          spacing: kSpace8,
          children: [
            for (final note in widget.notes.take(12))
              ActionChip(
                label: Text(note.title, overflow: TextOverflow.ellipsis),
                onPressed: widget.onOpenNote == null
                    ? null
                    : () => widget.onOpenNote!(note),
              ),
          ],
        ),
      ],
    ];
    if (map == null) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: kSpace16),
          child: Text(
            'Not mapped yet. Mapping downloads the current commit once, '
            'reads its folders, declarations and imports, and saves the map '
            'in the box, so other devices and agents can read it.',
            style: theme.textTheme.bodyMedium,
          ),
        ),
      );
    } else {
      children.addAll(_mapSection(context, map));
    }
    return ListView(
      key: const Key('repo-map-view'),
      padding: const EdgeInsets.all(kSpace16),
      children: children,
    );
  }

  List<Widget> _mapSection(BuildContext context, RepoMap map) {
    final theme = Theme.of(context);
    final langs = map.langs;
    final codeFiles = langs.values.fold(0, (s, n) => s + n);
    final commit = map.commit == null
        ? 'unpinned'
        : map.commit!.substring(0, math.min(7, map.commit!.length));
    final files = _files ??= _filesOf(map);
    return [
      const SizedBox(height: kSpace12),
      Text(
        '${_age(map)}Commit $commit · ${map.files.length} files · ${map.lines} lines'
        '${codeFiles == 0 ? '' : ' · ${langs.entries.take(4).map((e) => '${e.key} ${(100 * e.value / codeFiles).round()}%').join(', ')}'}',
        key: const Key('repo-map-summary'),
        style: theme.textTheme.bodyMedium,
      ),
      if (map.change != null) _changeTile(context, map, map.change!),
      if (map.readme != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => widget.onOpenUrl(_blob(map, map.readme!)),
            icon: const Icon(Icons.description_outlined),
            label: Text('Read ${map.readme}'),
          ),
        ),
      const SizedBox(height: kSpace12),
      Row(
        children: [
          Expanded(child: Text('Areas', style: theme.textTheme.titleMedium)),
          SegmentedButton<_Drawing>(
            key: const Key('repo-map-view-switch'),
            showSelectedIcon: false,
            segments: [
              if (map.areas.length > 1) ...const [
                ButtonSegment(
                  value: _Drawing.graph,
                  icon: Icon(Icons.hub_outlined),
                  tooltip: 'Graph',
                ),
                ButtonSegment(
                  value: _Drawing.layers,
                  icon: Icon(Icons.account_tree_outlined),
                  tooltip: 'Layers',
                ),
              ],
              const ButtonSegment(
                value: _Drawing.code,
                icon: Icon(Icons.code),
                tooltip: 'Code and unused code',
              ),
            ],
            // With one area there is nothing to draw but the code.
            emptySelectionAllowed: map.areas.length <= 1,
            selected: {
              if (map.areas.length > 1 || _drawing == _Drawing.code) _drawing,
            },
            onSelectionChanged: (v) =>
                setState(() => _drawing = v.firstOrNull ?? _Drawing.graph),
          ),
        ],
      ),
      Text(switch (_drawing) {
        _Drawing.layers =>
          'Each area sits above the areas it imports: entry points on '
              'top, foundations at the bottom. Tap an area for its files.',
        _Drawing.graph =>
          'Folders sized by files; a line means one area imports the '
              'other. Smaller folders are grouped. Tap a node, then Open '
              'to expand it (a group into its areas, an area into its '
              'most imported files).',
        _Drawing.code when map.dead == null =>
          'Only code counts here. The largest folders and files first. Update the map to find '
              'unused code.',
        _Drawing.code =>
          'Only code counts here. The largest folders and files first. Code that nothing uses, '
              'or only tests use, is highlighted. Names are compared, so '
              'check before you delete.',
      }, style: theme.textTheme.bodySmall),
      if (_drawing == _Drawing.code)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: kSpace8),
          child: SizeTreeView(
            key: const Key('repo-map-code'),
            tree: _code ??= codeSizeTree(map),
            onOpen: (path, node) => widget.onOpenUrl(_codeUrl(map, path, node)),
          ),
        )
      else if (map.areas.length > 1)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: kSpace8),
          child: SizedBox(
            key: Key(
              _drawing == _Drawing.layers
                  ? 'repo-area-layers'
                  : 'repo-area-graph',
            ),
            height: repoMapGraphHeight,
            child: ClipRRect(
              borderRadius: const BorderRadius.all(
                Radius.circular(kRadiusMedium),
              ),
              child: ColoredBox(
                color: theme.colorScheme.surfaceContainerLow,
                child: _drawing == _Drawing.layers
                    ? RepoLayersView(
                        layers: _layers ??= repoLayers(map),
                        selected: _selected == null
                            ? null
                            : '$repoGraphArea$_selected',
                        onTap: (id) => setState(() {
                          if (id.startsWith(repoGraphArea)) {
                            final area = id.substring(repoGraphArea.length);
                            _selected = _selected == area ? null : area;
                          } else {
                            // A folded group opens in the graph.
                            _drawing = _Drawing.graph;
                            _expanded.add(id);
                            _graph = null;
                          }
                        }),
                      )
                    : LayoutBuilder(
                        builder: (context, box) {
                          final narrow = box.maxWidth < 600;
                          if (narrow != _narrow) _graph = null;
                          _narrow = narrow;
                          return GraphView(
                            graph: _graph ??= repoMapGraph(
                              map,
                              _expanded,
                              notes: widget.notes,
                              namedBy: widget.namedBy,
                              named: [for (final m in widget.named) m.path],
                              narrow: narrow,
                            ),
                            currentPath: widget.namedBy?.path,
                            onOpenPath: (id) => _openGraphNode(map, id),
                          );
                        },
                      ),
              ),
            ),
          ),
        ),
      for (final area in map.areas)
        _areaTile(context, map, area, files[area.id] ?? const []),
      if (map.external.isNotEmpty) ...[
        const SizedBox(height: kSpace12),
        Text('Outside packages', style: theme.textTheme.titleMedium),
        Text(
          map.external.entries
              .take(20)
              .map((e) => '${e.key} (${e.value})')
              .join(', '),
          style: theme.textTheme.bodySmall,
        ),
      ],
      const SizedBox(height: kSpace12),
      Text(
        'Read by $repoMapExtractor@$repoMapVersion from '
        'folders, declarations, imports and calls; no AI.',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    ];
  }

  /// Where a node of the code tree is on GitHub: a folder, a file, or a
  /// declaration at its line.
  String _codeUrl(RepoMap map, String path, SizeNode node) {
    if (node.kind == 'folder') {
      return '${widget.repo.url}/tree/${map.commit ?? 'HEAD'}'
          '${path.isEmpty ? '' : '/${path.split('/').map(Uri.encodeComponent).join('/')}'}';
    }
    if (node.kind != 'code') return _blob(map, path);
    final file = map.files
        .where((f) => path == '${f.path}/${node.name}')
        .firstOrNull;
    final line = file?.defs.where((d) => d.name == node.name).firstOrNull?.line;
    return _blob(map, file?.path ?? path, line);
  }

  /// Open on a graph node: a group or area expands (or folds back), a file
  /// opens on GitHub at the pinned commit.
  void _openGraphNode(RepoMap map, String id) {
    if (id.startsWith(repoGraphFile)) {
      widget.onOpenUrl(_blob(map, id.substring(repoGraphFile.length)));
      return;
    }
    if (id.startsWith(repoGraphRepo)) {
      widget.onOpenUrl('${widget.repo.url}/tree/${map.commit ?? 'HEAD'}');
      return;
    }
    if (!id.startsWith(repoGraphArea) && !id.startsWith(repoGraphGroup)) {
      final note = [
        ...widget.notes,
        ?widget.namedBy,
      ].where((n) => n.path == id).firstOrNull;
      if (note != null) widget.onOpenNote?.call(note);
      return;
    }
    setState(() {
      if (!_expanded.remove(id)) _expanded.add(id);
      _graph = null;
      if (id.startsWith(repoGraphArea)) {
        _selected = id.substring(repoGraphArea.length);
      }
    });
  }

  String? _cardNote(String path) {
    final titles = widget.cards[path];
    return titles == null ? null : 'Cards: ${titles.join('; ')}';
  }

  /// Line, importers and first names of a named file, from the map.
  Widget? _fileNote(RepoMap? map, RepoFileMention m) {
    final file = map?.files.where((f) => f.path == m.path).firstOrNull;
    final parts = [
      ?_cardNote(m.path),
      if (m.line != null) 'line ${m.line}',
      if (file != null && file.importedBy > 0) 'imported by ${file.importedBy}',
      if (file != null && file.mainDefs.isNotEmpty)
        file.mainDefs.take(4).map((d) => d.name).join(', '),
    ];
    return parts.isEmpty
        ? null
        : Text(parts.join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis);
  }

  /// What changed since the previous pin: one line, opening to the files.
  Widget _changeTile(BuildContext context, RepoMap map, RepoMapChange change) {
    final theme = Theme.of(context);
    final from = change.from == null
        ? 'the last map'
        : change.from!.substring(0, math.min(7, change.from!.length));
    Widget group(String label, List<String> paths, int count, String? commit) {
      if (count == 0) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: kSpace8),
            child: Text('$label ($count)', style: theme.textTheme.labelLarge),
          ),
          for (final path in paths.take(_filesPerArea))
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.only(left: kSpace12),
              title: Text(path),
              onTap: () => widget.onOpenUrl(
                '${widget.repo.url}/blob/${commit ?? 'HEAD'}/'
                '${path.split('/').map(Uri.encodeComponent).join('/')}',
              ),
            ),
          if (count > _filesPerArea)
            Padding(
              padding: const EdgeInsets.only(left: kSpace12),
              child: Text(
                '${count - math.min(count, _filesPerArea)} more',
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
      );
    }

    return ExpansionTile(
      key: const Key('repo-map-change'),
      tilePadding: EdgeInsets.zero,
      leading: const Icon(Icons.difference_outlined),
      title: Text('Since $from', style: theme.textTheme.titleSmall),
      subtitle: Text(
        change.isEmpty ? 'No file changed' : change.summary,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        group('Added', change.added, change.addedCount, map.commit),
        group('Changed', change.changed, change.changedCount, map.commit),
        group('Removed', change.removed, change.removedCount, change.from),
      ],
    );
  }

  Widget _areaTile(
    BuildContext context,
    RepoMap map,
    RepoArea area,
    List<RepoFile> files,
  ) {
    final theme = Theme.of(context);
    final uses = map.areaEdges.where((e) => e.from == area.id).take(4);
    final usedBy = map.areaEdges.where((e) => e.to == area.id).length;
    final all = _showAll.contains(area.id);
    final shown = all ? files : files.take(_filesPerArea).toList();
    final selected = _selected == area.id;
    return ExpansionTile(
      // Rebuilt on selection so a tap in the graph opens the area.
      key: ValueKey('repo-area-${area.id}-$selected'),
      initiallyExpanded: selected,
      onExpansionChanged: (open) =>
          setState(() => _selected = open ? area.id : null),
      tilePadding: EdgeInsets.zero,
      title: Text(area.id, style: theme.textTheme.titleSmall),
      subtitle: Text(
        [
          '${area.files} ${area.files == 1 ? 'file' : 'files'}',
          ?area.mainLang,
          if (uses.isNotEmpty) 'uses ${uses.map((e) => e.to).join(', ')}',
          if (usedBy > 0) 'used by $usedBy',
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      children: [
        for (final file in shown)
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.only(left: kSpace12),
            title: Text(file.path),
            subtitle:
                file.mainDefs.isEmpty && !widget.cards.containsKey(file.path)
                ? null
                : Text(
                    [
                      ?_cardNote(file.path),
                      if (file.mainDefs.isNotEmpty)
                        file.mainDefs.take(8).map((d) => d.name).join(', '),
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
            trailing: file.importedBy == 0
                ? null
                : Tooltip(
                    message: 'Imported by ${file.importedBy} files',
                    child: Text('↑${file.importedBy}'),
                  ),
            onTap: () => widget.onOpenUrl(_blob(map, file.path)),
          ),
        if (files.length > shown.length)
          TextButton(
            onPressed: () => setState(() => _showAll.add(area.id)),
            child: Text('Show all ${files.length} files'),
          ),
      ],
    );
  }
}

/// The layers diagram: area boxes placed by the diagram engine's layered
/// layout, an arrow from each area to the areas it imports. Pans and zooms.
class RepoLayersView extends StatefulWidget {
  const RepoLayersView({
    super.key,
    required this.layers,
    required this.onTap,
    this.selected,
  });

  final RepoLayers layers;
  final ValueChanged<String> onTap;
  final String? selected;

  @override
  State<RepoLayersView> createState() => _RepoLayersViewState();
}

class _RepoLayersViewState extends State<RepoLayersView> {
  final _camera = TransformationController();
  RepoLayers? _placed;

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  /// Opens on the top layer: the corner of a wide drawing is empty.
  void _place(double width) {
    if (_placed == widget.layers || widget.layers.boxes.isEmpty) return;
    _placed = widget.layers;
    final top = widget.layers.boxes.reduce(
      (a, b) => b.rect.$2 < a.rect.$2 ? b : a,
    );
    _camera.value = Matrix4.translationValues(
      width / 2 - top.rect.$1 - top.rect.$3 / 2,
      kSpace8,
      0,
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _place(constraints.maxWidth);
      return _drawing(context);
    },
  );

  Widget _drawing(BuildContext context) {
    final layers = widget.layers;
    final selected = widget.selected;
    final onTap = widget.onTap;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return InteractiveViewer(
      transformationController: _camera,
      constrained: false,
      minScale: 0.3,
      maxScale: 2.5,
      boundaryMargin: const EdgeInsets.all(kSpace24),
      child: SizedBox(
        width: layers.width,
        height: layers.height,
        child: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _LayersPainter(layers, scheme.outline),
              ),
            ),
            for (final box in layers.boxes)
              Positioned(
                left: box.rect.$1,
                top: box.rect.$2,
                width: box.rect.$3,
                height: box.rect.$4,
                child: Material(
                  key: ValueKey('repo-layer-${box.id}'),
                  color: box.id == selected
                      ? scheme.primaryContainer
                      : box.id.startsWith(repoGraphGroup)
                      ? scheme.surfaceContainerHigh
                      : scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(kSpace8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(kSpace8),
                    onTap: () => onTap(box.id),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: kSpace8),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            box.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.labelMedium,
                          ),
                          Text(
                            '${box.files} ${box.files == 1 ? 'file' : 'files'}',
                            style: text.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LayersPainter extends CustomPainter {
  _LayersPainter(this.layers, this.color);
  final RepoLayers layers;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rects = {
      for (final b in layers.boxes)
        b.id: Rect.fromLTWH(b.rect.$1, b.rect.$2, b.rect.$3, b.rect.$4),
    };
    for (final (from, to, count) in layers.edges) {
      final a = rects[from], b = rects[to];
      if (a == null || b == null) continue;
      final down = b.center.dy >= a.center.dy;
      final start = down ? a.bottomCenter : a.topCenter;
      final end = down ? b.topCenter : b.bottomCenter;
      final paint = Paint()
        ..color = color.withValues(alpha: 0.7)
        ..strokeWidth = 1 + math.min(3.0, math.log(count + 1) / math.ln2 / 2)
        ..style = PaintingStyle.stroke;
      canvas.drawLine(start, end, paint);
      final dir = (end - start);
      final len = dir.distance;
      if (len == 0) continue;
      final unit = dir / len;
      final normal = Offset(-unit.dy, unit.dx);
      final tip = end;
      final path = Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(
          (tip - unit * 8 + normal * 4).dx,
          (tip - unit * 8 + normal * 4).dy,
        )
        ..lineTo(
          (tip - unit * 8 - normal * 4).dx,
          (tip - unit * 8 - normal * 4).dy,
        )
        ..close();
      canvas.drawPath(path, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_LayersPainter old) =>
      old.layers != layers || old.color != color;
}
