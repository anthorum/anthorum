import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:tylog_core/tylog_core.dart';

import 'constants.dart';
import 'loading.dart';

/// The area map draws at most this many areas; more become a list only
/// (node-link reads worse than a list past a few dozen nodes, Ghoniem 2005).
const repoMapMaxDrawnAreas = 24;

/// Files listed per area before "Show all".
const _filesPerArea = 40;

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

  @override
  State<RepoMapView> createState() => _RepoMapViewState();
}

class _RepoMapViewState extends State<RepoMapView> {
  late RepoMap? _map = widget.map;
  String? _step;
  String? _error;
  String? _selected;
  final _showAll = <String>{};

  Future<void> _update() async {
    setState(() {
      _step = 'Starting';
      _error = null;
    });
    try {
      final map = await widget.onUpdate((step) {
        if (mounted) setState(() => _step = step);
      });
      if (mounted) setState(() => _map = map);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _step = null);
    }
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
            'Could not map ${widget.repo.slug}: $_error',
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ),
      if (widget.named.isNotEmpty) ...[
        const SizedBox(height: kSpace12),
        Text(
          'Files this note names',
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
        Text('Notes about it', style: theme.textTheme.titleSmall),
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
            'in the vault, so other devices and agents can read it.',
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
    final drawn = map.areas.length <= repoMapMaxDrawnAreas;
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
    return [
      const SizedBox(height: kSpace12),
      Text(
        'Commit $commit · ${map.files.length} files · ${map.lines} lines'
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
      Text('Areas', style: theme.textTheme.titleMedium),
      Text(
        drawn
            ? 'Folders sized by files; a line means one area imports the other. '
                  'Tap an area to list its files.'
            : '${map.areas.length} areas: too many to draw, listed below.',
        style: theme.textTheme.bodySmall,
      ),
      if (drawn && map.areas.length > 1)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: kSpace8),
          child: RepoAreaGraph(
            map: map,
            selected: _selected,
            onSelect: (id) =>
                setState(() => _selected = _selected == id ? null : id),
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
        'Read by ${map.toJson()['extractor']}@${map.toJson()['version']} from '
        'folders, declarations and imports; no AI. Calls between functions '
        'are not traced.',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    ];
  }

  /// Line, importers and first names of a named file, from the map.
  Widget? _fileNote(RepoMap? map, RepoFileMention m) {
    final file = map?.files.where((f) => f.path == m.path).firstOrNull;
    final parts = [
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
            subtitle: file.mainDefs.isEmpty
                ? null
                : Text(
                    file.mainDefs.take(8).map((d) => d.name).join(', '),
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

/// The areas of one repository as nodes on a circle (in map order, so the same
/// map always draws the same picture), with a line where one area imports
/// another. Node area follows file count, line width the number of importing
/// files.
class RepoAreaGraph extends StatelessWidget {
  const RepoAreaGraph({
    super.key,
    required this.map,
    required this.onSelect,
    this.selected,
    this.height = 300,
  });
  final RepoMap map;
  final String? selected;
  final void Function(String area) onSelect;
  final double height;

  static List<Offset> positions(int count, Size size) {
    final center = size.center(Offset.zero);
    final radius = math.max(0.0, math.min(size.width, size.height) / 2 - 36);
    return [
      for (var i = 0; i < count; i++)
        count == 1
            ? center
            : center +
                  Offset(
                    radius * math.cos(-math.pi / 2 + 2 * math.pi * i / count),
                    radius * math.sin(-math.pi / 2 + 2 * math.pi * i / count),
                  ),
    ];
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, height);
        final points = positions(map.areas.length, size);
        return GestureDetector(
          key: const Key('repo-area-graph'),
          onTapUp: (details) {
            var best = -1;
            var bestDistance = 40.0;
            for (var i = 0; i < points.length; i++) {
              final d = (points[i] - details.localPosition).distance;
              if (d < bestDistance) {
                best = i;
                bestDistance = d;
              }
            }
            if (best >= 0) onSelect(map.areas[best].id);
          },
          child: CustomPaint(
            size: size,
            painter: _AreaPainter(
              map: map,
              points: points,
              selected: selected,
              scheme: Theme.of(context).colorScheme,
              textStyle:
                  Theme.of(context).textTheme.labelSmall ?? const TextStyle(),
            ),
          ),
        );
      },
    ),
  );
}

class _AreaPainter extends CustomPainter {
  _AreaPainter({
    required this.map,
    required this.points,
    required this.selected,
    required this.scheme,
    required this.textStyle,
  });
  final RepoMap map;
  final List<Offset> points;
  final String? selected;
  final ColorScheme scheme;
  final TextStyle textStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final index = {
      for (var i = 0; i < map.areas.length; i++) map.areas[i].id: i,
    };
    final most = map.areas.fold(1, (m, a) => math.max(m, a.files));
    double radius(RepoArea a) => 6 + 16 * math.sqrt(a.files / most);
    for (final edge in map.areaEdges) {
      final from = index[edge.from], to = index[edge.to];
      if (from == null || to == null) continue;
      final lit =
          selected == null || selected == edge.from || selected == edge.to;
      canvas.drawLine(
        points[from],
        points[to],
        Paint()
          ..color = (lit ? scheme.primary : scheme.outlineVariant).withValues(
            alpha: lit ? 0.55 : 0.25,
          )
          ..strokeWidth = 1 + math.log(edge.count) / math.ln2 * 0.8,
      );
    }
    for (var i = 0; i < map.areas.length; i++) {
      final area = map.areas[i];
      final isSelected = area.id == selected;
      canvas.drawCircle(
        points[i],
        radius(area),
        Paint()
          ..color = isSelected ? scheme.primary : scheme.secondaryContainer,
      );
      canvas.drawCircle(
        points[i],
        radius(area),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = scheme.outline,
      );
      final label = TextPainter(
        text: TextSpan(
          text: area.id,
          style: textStyle.copyWith(
            color: scheme.onSurface,
            fontWeight: isSelected ? FontWeight.bold : null,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: 120);
      label.paint(
        canvas,
        points[i] + Offset(-label.width / 2, radius(area) + 2),
      );
    }
  }

  @override
  bool shouldRepaint(_AreaPainter old) =>
      old.map != map || old.selected != selected || old.scheme != scheme;
}
