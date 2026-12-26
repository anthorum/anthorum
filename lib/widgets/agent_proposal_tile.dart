import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../incoming_writes.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';

/// The second line of a proposal: what it does, which agent, and its first
/// words, as `Add · claude-code · Buy putty`.
String agentProposalSubtitle(AgentProposal proposal, {bool open = true}) {
  final edit = proposal.edits.first;
  Iterable<String> lines(String text) =>
      text.split('\n').map((line) => line.trim()).where((l) => l.isNotEmpty);
  final old = lines(edit.before).toSet();
  final words = lines(
    edit.after,
  ).firstWhere((line) => !old.contains(line), orElse: () => '');
  return [
    if (!open)
      'The page changed since'
    else
      switch (edit.kind) {
        'create' => 'New page',
        'append' => 'Add',
        _ => words.isEmpty ? 'Remove' : 'Change',
      },
    proposal.client,
    if (proposal.edits.length > 1) '${proposal.edits.length} pages',
    if (words.isNotEmpty) words,
  ].join(' · ');
}

/// One tile for each waiting suggestion.
List<Widget> agentProposalTiles(
  List<AgentEditRow> rows,
  void Function(AgentProposal proposal, bool accept) decide,
) => [
  for (final (:proposal, :open) in rows)
    AgentProposalTile(
      key: ValueKey('agent-${proposal.id}'),
      proposal: proposal,
      open: open,
      onAccept: () => decide(proposal, true),
      onReject: () => decide(proposal, false),
    ),
];

/// One change an agent suggests to a page (SL.8), in two short lines; a tap
/// shows the whole text. A page that changed at that place since can only be
/// rejected: the person's own text wins.
class AgentProposalTile extends StatefulWidget {
  const AgentProposalTile({
    super.key,
    required this.proposal,
    required this.open,
    required this.onAccept,
    required this.onReject,
  });

  final AgentProposal proposal;

  /// Whether it still fits into its pages.
  final bool open;
  final VoidCallback onAccept;
  final VoidCallback onReject;

  @override
  State<AgentProposalTile> createState() => _AgentProposalTileState();
}

class _AgentProposalTileState extends State<AgentProposalTile> {
  var _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final proposal = widget.proposal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          contentPadding: const EdgeInsets.only(left: kSpace16, right: kSpace4),
          title: Text(
            proposal.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            agentProposalSubtitle(proposal, open: widget.open),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => setState(() => _expanded = !_expanded),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.open)
                IconButton(
                  tooltip: 'Accept change',
                  icon: const Icon(AppIcons.accept),
                  onPressed: widget.onAccept,
                ),
              IconButton(
                tooltip: 'Reject change',
                icon: const Icon(AppIcons.close),
                onPressed: widget.onReject,
              ),
            ],
          ),
        ),
        if (_expanded)
          for (final edit in proposal.edits)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                kSpace16,
                0,
                kSpace16,
                kSpace8,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (proposal.edits.length > 1)
                    Text(edit.path, style: theme.textTheme.labelMedium),
                  if (edit.before.trim().isNotEmpty)
                    Text(
                      edit.before.trim(),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        decoration: TextDecoration.lineThrough,
                      ),
                    ),
                  if (edit.after.trim().isNotEmpty)
                    Text(edit.after.trim(), style: theme.textTheme.bodySmall),
                ],
              ),
            ),
      ],
    );
  }
}
