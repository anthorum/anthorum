// Surface: moreIncoming
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../ds/app_icons.dart';
import '../ds/constants.dart';

String proposalPlainLine(String source) =>
    enrichPlainLine(source)
        .replaceAllMapped(RegExp(r'\\(.)'), (match) => match[1]!);

TextRange? proposalBoldRange(String line, String name) {
  if (name.isEmpty) return null;
  final pattern = RegExp(
    r'(?<![\w.@/])' + RegExp.escape(name) + r'(?!\w|[./]\w)',
    caseSensitive: false,
  );
  final match = pattern.firstMatch(line);
  return match == null ? null : TextRange(start: match.start, end: match.end);
}

typedef ProposedMention = ({
  String path,
  String title,
  String subtitle,
  String line,
});

/// The lines of the pages that name [entity], the first [limit] when given;
/// [read] gives a page's text.
Future<List<ProposedMention>> proposedLines(
  ProposedEntity entity,
  Map<String, EnrichMentions> mentions,
  VaultIndex index,
  Future<String> Function(String path) read, {
  int? limit,
}) async {
  final variants = entity.surfaces.map(enrichKey).toSet();
  final result = <ProposedMention>[];
  var unnamed = 0;
  for (final path in entity.notes) {
    // Incoming waits for one line: a few pages that lost the name are enough.
    if (limit != null && unnamed == 3) break;
    final matching =
        mentions[path]?.mentions
            .where((m) => variants.contains(enrichKey(m.surface)))
            .toList() ??
        [];
    if (matching.isEmpty) continue;
    try {
      final sourceLines = (await read(path)).split('\n');
      final shown = <int>{};
      for (final mention in matching) {
        // The page may have changed since it was read: the line that has the
        // name now, not the one that had it.
        bool names(int line) =>
            line >= 1 &&
            line <= sourceLines.length &&
            enrichSurfaceIndex(sourceLines[line - 1], mention.surface) >= 0;
        final line = names(mention.line)
            ? mention.line
            : [
                for (var n = 1; n <= sourceLines.length; n++)
                  if (names(n)) n,
              ].firstOrNull;
        if (line == null || !shown.add(line)) continue;
        result.add((
          path: path,
          title: index.notesByPath[path]?.title ?? path,
          subtitle: path.split('/').first,
          line: proposalPlainLine(sourceLines[line - 1]),
        ));
        if (result.length == limit) return result;
      }
      if (shown.isEmpty) unnamed++;
    } on Exception catch (_) {
      // A missing note must not prevent other proposals from loading.
    }
  }
  return result;
}

class ProposedEntityCard extends StatelessWidget {
  const ProposedEntityCard({
    super.key,
    required this.entity,
    required this.exampleLine,
    required this.onCreate,
    required this.onAddToPage,
    required this.onReject,
    required this.onChangeType,
    this.onOpenInGraph,
  });

  final ProposedEntity entity;
  final String exampleLine;
  final VoidCallback onCreate;

  /// The name belongs to a page that is there.
  final VoidCallback onAddToPage;
  final VoidCallback onReject;
  final VoidCallback onChangeType;
  final VoidCallback? onOpenInGraph;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = entity.notes.length;
    return Card(
      key: ValueKey('proposed-card-${entity.key}'),
      child: Padding(
        padding: const EdgeInsets.all(kSpace16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(entity.name, style: theme.textTheme.titleMedium),
            Text(
              '${entity.type} · $count ${count == 1 ? 'page' : 'pages'} · ${entity.sources.join(' + ')}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: kSpace8),
            if (exampleLine.isNotEmpty) ...[
              _mentionLine(exampleLine, entity.name, theme.textTheme.bodySmall),
              const SizedBox(height: kSpace8),
            ],
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: kSpace4,
                    children: [
                      FilledButton.tonal(
                        key: ValueKey('proposed-create-${entity.key}'),
                        onPressed: onCreate,
                        child: const Text('Create page'),
                      ),
                      TextButton(
                        key: ValueKey('proposed-add-${entity.key}'),
                        onPressed: onAddToPage,
                        child: const Text('Add to page'),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<VoidCallback>(
                  key: ValueKey('proposed-more-${entity.key}'),
                  tooltip: 'More options',
                  icon: const Icon(AppIcons.overflowVertical),
                  onSelected: (action) => action(),
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      key: ValueKey('proposed-reject-${entity.key}'),
                      value: onReject,
                      child: const Text('Not a person or place'),
                    ),
                    PopupMenuItem(
                      key: ValueKey('proposed-type-${entity.key}'),
                      value: onChangeType,
                      child: const Text('Change type'),
                    ),
                    if (onOpenInGraph != null)
                      PopupMenuItem(
                        key: ValueKey('proposed-graph-${entity.key}'),
                        value: onOpenInGraph!,
                        child: const Text('Open in graph'),
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class ProposedEntitySheet extends StatefulWidget {
  const ProposedEntitySheet({
    super.key,
    required this.entity,
    required this.mentions,
    required this.onCreate,
    required this.onAddToPage,
    required this.onReject,
  });

  final ProposedEntity entity;
  final List<ProposedMention> mentions;
  final void Function(String type) onCreate;
  final VoidCallback onAddToPage;
  final VoidCallback onReject;

  @override
  State<ProposedEntitySheet> createState() => _ProposedEntitySheetState();
}

class _ProposedEntitySheetState extends State<ProposedEntitySheet> {
  late String _type = widget.entity.type;

  @override
  void didUpdateWidget(covariant ProposedEntitySheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entity.key != widget.entity.key) {
      _type = widget.entity.type;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = widget.entity.notes.length;
    final sources = widget.entity.sources.length;
    return ListView(
      padding: const EdgeInsets.all(kSpace16),
      children: [
        Text(widget.entity.name, style: theme.textTheme.titleLarge),
        const SizedBox(height: kSpace4),
        Text(
          'Proposed ${widget.entity.type} · $count ${count == 1 ? 'page' : 'pages'} · $sources ${sources == 1 ? 'source' : 'sources'}',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: kSpace16),
        Wrap(
          spacing: kSpace8,
          runSpacing: kSpace8,
          children: [
            for (final type in [
              'person',
              'place',
              'organization',
              'software',
              'project',
              'topic',
            ])
              ChoiceChip(
                key: ValueKey('proposed-chip-$type'),
                label: Text('${type[0].toUpperCase()}${type.substring(1)}'),
                selected: _type == type,
                onSelected: (_) => setState(() => _type = type),
              ),
          ],
        ),
        const Divider(height: kSpace24),
        Text('Mentioned in', style: theme.textTheme.labelMedium),
        const SizedBox(height: kSpace8),
        for (final mention in widget.mentions)
          Padding(
            padding: const EdgeInsets.only(bottom: kSpace8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(mention.title, style: theme.textTheme.titleSmall),
                _mentionLine(
                  mention.line,
                  widget.entity.name,
                  theme.textTheme.bodySmall,
                ),
                Text(mention.subtitle, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        FilledButton(
          key: const ValueKey('proposed-sheet-create'),
          onPressed: () => widget.onCreate(_type),
          child: const Text('Create page'),
        ),
        const SizedBox(height: kSpace8),
        Text(
          'Adds a link in $count ${count == 1 ? 'page' : 'pages'}, you review the changes',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: kSpace8),
        TextButton(
          key: const ValueKey('proposed-sheet-add'),
          onPressed: widget.onAddToPage,
          child: const Text('Add to page'),
        ),
        TextButton(
          key: const ValueKey('proposed-sheet-reject'),
          onPressed: widget.onReject,
          child: const Text('Not a person or place'),
        ),
      ],
    );
  }
}

Widget _mentionLine(String line, String name, TextStyle? style) {
  final match = proposalBoldRange(line, name);
  return Text.rich(
    style: style,
    TextSpan(
      children: match == null
          ? [TextSpan(text: line)]
          : [
              TextSpan(text: line.substring(0, match.start)),
              TextSpan(
                text: line.substring(match.start, match.end),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              TextSpan(text: line.substring(match.end)),
            ],
    ),
  );
}
