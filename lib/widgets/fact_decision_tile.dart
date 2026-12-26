import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';

/// The second line of a decision tile: why it waits, who wrote it, where it
/// came from, when it holds and what it cites, as
/// `New decision · user · session · from 2026-12-01 · owner/name:path +1`.
///
/// One held back (SL.9) says instead what stands now in the paragraph it
/// rests on, or that nothing does.
String factDecisionSubtitle(
  AgentFact fact,
  String status, {
  Map<String, ({String path, String text})?> now = const {},
}) {
  if (now.isNotEmpty) {
    return now.values.contains(null)
        ? 'The text it rests on is gone'
        : 'Your text changed · now: ${now.values.map((n) => n!.text).join(' · ')}';
  }
  final parts = <String>[
    status == 'edited' ? 'Edited since accepted' : 'New decision',
    ?fact.agent,
    ?fact.source,
    ?factValidity(fact),
    if (fact.citeTexts.isNotEmpty)
      fact.citeTexts.length == 1
          ? _shortCite(fact.citeTexts.first)
          : '${_shortCite(fact.citeTexts.first)} +${fact.citeTexts.length - 1}',
  ];
  return parts.join(' · ');
}

/// When [fact] holds (GF.4b): `2026-12-01 – 2026-12-31`, `from 2026-12-01`,
/// `until 2026-12-31`, or null when it has no dates.
String? factValidity(AgentFact fact) =>
    switch ((fact.validFrom, fact.validUntil)) {
      (final from?, final until?) => '$from – $until',
      (final from?, null) => 'from $from',
      (null, final until?) => 'until $until',
      (null, null) => null,
    };

// Drops the pinned commit: `o/r@abc1234:lib/a.dart` reads `o/r:lib/a.dart`.
String _shortCite(String cite) =>
    cite.replaceFirst(RegExp(r'@[0-9a-fA-F]{7,40}:'), ':');

/// One agent memory decision waiting in Incoming (ADR 0009, AMS.5), in two
/// short lines: the statement, then why it waits and what it cites, with
/// accept and retract as icons. Both write the same human decision row as
/// `anthorum facts accept|retract`.
///
/// For a decision held back by a correction they read "Still holds" and
/// "Drop"; without a text to rest on it can only be dropped.
class FactDecisionTile extends StatelessWidget {
  const FactDecisionTile({
    super.key,
    required this.fact,
    required this.status,
    this.now = const {},
    required this.onAccept,
    required this.onRetract,
  });

  final AgentFact fact;
  final String status;

  /// What the changed paragraphs say now ([WaitingFact.now]).
  final Map<String, ({String path, String text})?> now;
  final VoidCallback onAccept;
  final VoidCallback onRetract;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    visualDensity: VisualDensity.compact,
    contentPadding: const EdgeInsets.only(left: kSpace16, right: kSpace4),
    title: Text(fact.statement, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(
      factDecisionSubtitle(fact, status, now: now),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!now.values.contains(null))
          IconButton(
            tooltip: now.isEmpty ? 'Accept decision' : 'Still holds',
            icon: const Icon(AppIcons.accept),
            onPressed: onAccept,
          ),
        IconButton(
          tooltip: now.isEmpty ? 'Retract decision' : 'Drop',
          icon: const Icon(AppIcons.close),
          onPressed: onRetract,
        ),
      ],
    ),
  );
}
