// Feature: graph
import 'package:anthorum_core/anthorum_core.dart'
    show GraphWays, WayStep, openTasksByPage, repoNodePrefix, waysOfBox;
import 'package:anthorum_core/graph.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/ds.dart';
import 'package:anthorum_ui/ds/note_picker_sheet.dart';
import 'package:material_ui/material_ui.dart';

// Frame: graph_connections_sheet
/// Graph > a chosen page > How it connects: the pages close to [page] but not
/// linked with it and, after another page is chosen, the way to that one. Pops
/// the path of a tapped page.
class GraphConnectionsSheet extends StatefulWidget {
  const GraphConnectionsSheet({
    super.key,
    required this.index,
    required this.page,
    this.now,
  });

  final VaultIndex index;
  final NoteRef page;

  /// Today; a date of another year names its year.
  final DateTime? now;

  @override
  State<GraphConnectionsSheet> createState() => _GraphConnectionsSheetState();
}

class _GraphConnectionsSheetState extends State<GraphConnectionsSheet> {
  // ponytail: on the UI isolate, like the Network map; 0.2 to 0.3 s for 14,000
  // made-up pages in a debug run on a computer.
  late final GraphWays<GraphEdge> _ways = waysOfBox(widget.index);
  late final _tasks = openTasksByPage(widget.index.tasks);
  late final _close = _ways.closeTo(
    widget.page.path,
    keep: widget.index.notesByPath.containsKey,
  );

  NoteRef? _other;
  List<WayStep<GraphEdge>>? _way;

  Future<void> _choose() async {
    final chosen = await showAppSheet<Object>(
      context,
      isScrollControlled: true,
      // Lifts the sheet above the keyboard.
      builder: (sheet) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
        child: NotePickerSheet(
          notes: [
            for (final note in widget.index.notes)
              if (note.path != widget.page.path) note,
          ],
          showDismissHint: false,
          subtitleFor: (note) => note.path,
        ),
      ),
    );
    if (chosen is! NoteRef || !mounted) return;
    setState(() {
      _other = chosen;
      _way = _ways.between(widget.page.path, chosen.path);
    });
  }

  /// A page's title, `#tag`, a paper's key or a repository's name.
  String _nameOf(String id) =>
      widget.index.notesByPath[id]?.title ??
      (id.startsWith('concept:')
          ? '#${id.substring('concept:'.length)}'
          : id.startsWith(repoNodePrefix)
          ? id.substring(repoNodePrefix.length)
          : id.replaceFirst('cite:', ''));

  /// What is known of a page's state: open tasks and the last change.
  List<String> _stateOf(NoteRef note) => [
    if (_tasks[note.path] case final n?) '$n open ${n == 1 ? 'task' : 'tasks'}',
    if (note.modifiedMillis case final at?)
      'changed ${_day(DateTime.fromMillisecondsSinceEpoch(at))}',
  ];

  String _day(DateTime day) => day.year == (widget.now ?? DateTime.now()).year
      ? dayMonth(day)
      : dayMonthYear(day);

  String _relation(WayStep<GraphEdge> step) {
    final hub = step.forward ? step.to : step.from;
    if (hub.startsWith('concept:')) {
      return step.forward ? 'has the tag' : 'also on';
    }
    if (hub.startsWith(repoNodePrefix)) {
      return step.forward ? 'is about' : 'also the subject of';
    }
    if (step.by.kind == GraphEdgeKind.citation) {
      return step.forward ? 'cites' : 'cited by';
    }
    return step.by.mutual
        ? 'linked both ways'
        : step.forward
        ? 'links to'
        : 'linked from';
  }

  Widget _row(String id, {List<String> shared = const []}) {
    final note = widget.index.notesByPath[id];
    final line = [
      if (shared.isNotEmpty)
        'In common: ${shared.take(3).map(_nameOf).join(', ')}'
            '${shared.length > 3 ? ', +${shared.length - 3}' : ''}',
      if (note != null) ..._stateOf(note),
    ].join(' · ');
    return ListTile(
      leading: Icon(
        note != null
            ? iconForKind(note.kind)
            : id.startsWith('concept:')
            ? Icons.sell_outlined
            : Icons.hub_outlined,
      ),
      title: Text(_nameOf(id), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: line.isEmpty
          ? null
          : Text(line, maxLines: 2, overflow: TextOverflow.ellipsis),
      onTap: note == null ? null : () => Navigator.pop(context, id),
    );
  }

  List<Widget> _wayTo(NoteRef other) {
    final way = _way;
    if (way == null) {
      return [
        AppSectionHeader(title: 'To ${other.title}'),
        const ListTile(title: Text('No way between these two pages.')),
      ];
    }
    return [
      AppSectionHeader(
        title: way.length == 1
            ? 'Linked directly'
            : '${way.length} steps to ${other.title}',
      ),
      _row(widget.page.path),
      for (final step in way) ...[
        Row(
          spacing: kSpace16,
          children: [
            const SizedBox(
              width: kIcon,
              child: Icon(Icons.arrow_downward, size: kIconInline),
            ),
            Text(
              _relation(step),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        _row(step.to),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => AppSheet(
    title: 'How it connects',
    subtitle: widget.page.title,
    children: [
      // Surface: moreGraph
      ListTile(
        key: const Key('connect-to'),
        leading: const Icon(Icons.route_outlined),
        title: const Text('Connect to another page'),
        subtitle: const Text('See the way between the two'),
        onTap: _choose,
      ),
      if (_other case final other?)
        ..._wayTo(other)
      else ...[
        const AppSectionHeader(title: 'Close, but not linked yet'),
        if (_close.isEmpty)
          const ListTile(
            title: Text(
              'No unlinked page shares a link or a tag with this one.',
            ),
          ),
        for (final c in _close) _row(c.id, shared: c.shared),
      ],
    ],
  );
}
