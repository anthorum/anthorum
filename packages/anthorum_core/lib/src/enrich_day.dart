/// Puts one day's link, tag, marker and loan offers together.
library;

import 'enrich.dart';
import 'enrich_alias.dart';
import 'helper_name.dart';
import 'loan.dart';
import 'models.dart';
import 'scanner.dart';
import 'values.dart';

typedef EnrichDayResolution = ({
  List<EnrichDecision> decisions,
  List<String> tags,
  List<EnrichMarkerOffer> markers,
  List<EnrichLoanOffer> loans,
});

/// Resolves one day-log's extracted suggestions and removes links already in
/// its text. Kept pure so callers can run the vault-wide scans off-isolate.
EnrichDayResolution resolveEnrichDay(
  EnrichMentions mentions,
  NoteRef note,
  EnrichMemory memory,
  VaultIndex index,
  String source,
) {
  final typed = scanNote(note.path, stripAutoEntities(source)).outgoingLinks;
  final lines = source.split('\n');
  mentions = EnrichMentions(
    note: mentions.note,
    contentSha: mentions.contentSha,
    model: mentions.model,
    mentions: [
      for (final mention in mentions.mentions)
        if (mention.line > 0 &&
            mention.line <= lines.length &&
            // Drop only a surface that sits inside a longer word ("Андрей"
            // in "Андрейб"); one absent from the line stays as before.
            (enrichIsPlain(lines[mention.line - 1], mention.surface) ||
                !lines[mention.line - 1].toLowerCase().contains(
                  mention.surface.toLowerCase(),
                )))
          mention,
    ],
    keywords: mentions.keywords,
    markers: mentions.markers,
    loans: mentions.loans,
  );
  mentions = applyAliasHits(mentions, memory.aliasIndex.scan(source), lines);
  final allDecisions = resolveMentions(mentions, note, memory);
  return (
    decisions: [
      for (final decision in allDecisions)
        if ((decision.status != EnrichStatus.linked ||
                !typed.contains(decision.target!.id)) &&
            !enrichLinkedOnLine(decision.mention, lines) &&
            !_isSelfLink(decision, lines))
          decision,
    ],
    tags: enrichTags(mentions.keywords, index, memory: memory),
    markers: enrichMarkerOffers(mentions, source, memory),
    loans: enrichLoanOffers(
      mentions,
      source,
      memory,
      allDecisions,
      noteDate: note.kind == 'daily'
          ? DateTime.tryParse(dailyDayOf(note) ?? '')
          : null,
    ),
  );
}

/// The target is already linked on the decision's own line.
bool _isSelfLink(EnrichDecision decision, List<String> lines) {
  final target = decision.target;
  final n = decision.mention.line;
  return target != null &&
      n > 0 &&
      n <= lines.length &&
      helperNames.any(
        (name) =>
            lines[n - 1].contains('#$name.ref-note(${typstString(target.id)})'),
      );
}
