import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/anthorum_core.dart';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'vault.dart';
import 'package:anthorum_ui/date_format.dart';

/// Incoming says this after a page took a change and the ledger did not.
const pageChangedText =
    'The page was changed. Only your decision could not be recorded.';

/// Incoming says this while an answer waits to be written.
const answerWaitsText =
    'Your answer is not saved in the vault yet. Anthorum keeps it and tries '
    'again.';

/// The ledger rows of what was linked and tagged without asking.
List<EnrichFeedback> automaticFeedback(
  String path,
  String at,
  String origin,
  List<EnrichDecision> links,
  Set<EnrichDecision> written,
  List<String> tags,
) => [
  for (final decision in links)
    EnrichFeedback(
      surface: decision.mention.surface,
      entity: decision.target!.id,
      accepted: true,
      note: path,
      at: at,
      proposedBy: 'auto',
      linked: written.contains(decision),
      origin: origin,
    ),
  for (final tag in tags)
    EnrichFeedback(
      surface: tag,
      entity: enrichTagEntity(tag),
      accepted: true,
      note: path,
      at: at,
      proposedBy: 'auto',
      origin: origin,
    ),
];

/// `Thu 22 Oct` for a day page, else the file's name.
String enrichDayLabel(String path) {
  final name = path.split('/').last.replaceFirst(RegExp(r'\.typ$'), '');
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(name);
  if (match == null) return name;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return name;
  return '${weekdayName(date.weekday, short: true)} ${dayMonth(date)}';
}

// One argument each, so that `compute` can run them off the UI isolate.

EnrichMemory buildEnrichMemory(
  (VaultIndex, List<EnrichFeedback>, Ontology) input,
) => EnrichMemory.build(input.$1, input.$2, input.$3);

typedef EnrichPageWork = ({
  String path,
  NoteRef ref,
  String source,
  EnrichMentions mentions,
});

List<EnrichDayResolution> resolveEnrichPage(
  (List<EnrichPageWork>, EnrichMemory, VaultIndex) input,
) => [
  for (final work in input.$1)
    resolveEnrichDay(work.mentions, work.ref, input.$2, input.$3, work.source),
];

/// What a page shows: the worker's [found], and the loans typed in [source].
/// Without [found] (nothing read, or the text changed since) only the loans.
({
  List<EnrichDecision> decisions,
  List<String> tags,
  List<EnrichMarkerOffer> markers,
  List<EnrichLoanOffer> loans,
  List<EnrichArticleTag> articleTags,
  String source,
})
enrichView(
  NoteRef ref,
  String source,
  EnrichDayResolution? found,
  EnrichMemory memory,
  VaultIndex index,
) {
  final typed = typedLoanOffers(
    source,
    ref.id,
    index,
    noteDate: DateTime.tryParse(dailyDayOf(ref) ?? ref.date ?? ''),
  );
  bool isTyped(int line) => typed.any((loan) => loan.line == line);
  return (
    decisions: [
      for (final d in found?.decisions ?? const <EnrichDecision>[])
        if (!isTyped(d.mention.line)) d,
    ],
    tags: found?.tags ?? const [],
    markers: found?.markers ?? const [],
    loans: [
      for (final offer in found?.loans ?? const <EnrichLoanOffer>[])
        if (!isTyped(offer.line)) offer,
      ...typed,
    ],
    articleTags: found == null
        ? const []
        : enrichArticleTags(source.split('\n'), index, memory: memory),
    source: source,
  );
}

typedef ProposalInputs = ({
  Map<String, EnrichMentions> mentions,
  List<EnrichFeedback> ledger,
});

final _proposalInputs = Expando<(String, ProposalInputs)>();

/// What new pages are suggested from: every mention and answer. Read again
/// only when one of those files changed; the index changes at every save.
Future<ProposalInputs> readProposalInputs(VaultStorage storage) async {
  final files = <String>[];
  var known = true;
  for (final dir in const [
    enrichBundlesDir,
    enrichMentionsDir,
    enrichFeedbackDir,
    enrichShownDir,
  ]) {
    if (!await storage.exists(dir)) continue;
    for (final file in await storage.list(path: dir, recursive: true)) {
      if (file.isDirectory) continue;
      known &= file.size != null && file.modified != null;
      files.add('${file.path} ${file.size} ${file.modified}');
    }
  }
  final state = (files..sort()).join('\n');
  if (_proposalInputs[storage] case (
    final old,
    final inputs,
  ) when known && old == state) {
    return inputs;
  }
  var unread = false;
  final inputs = (
    mentions: await loadAllEnrichMentions(
      storage,
      onUnread: () => unread = true,
    ),
    ledger: [
      for (final row in await loadEnrichLessons(storage))
        if (row.signal == null) row,
      ...await loadEnrichShown(storage),
    ],
  );
  _proposalInputs[storage] = unread ? null : (state, inputs);
  return inputs;
}

/// The origin of a suggestion made from the note at [path].
Future<String> mentionOrigin(
  Vault vault,
  String path,
  EnrichMentions? mentions,
) => proposalOrigin(
  vault.storage,
  path,
  madeOn: mentions?.host,
  host: mentions?.host == null ? null : healHost(),
);

final _signalsAt = Expando<DateTime>();

/// Once a day for each open vault: what the user said without answering, for
/// the feedback ledger. Nothing when it is not due or the vault can't be read.
Future<List<EnrichFeedback>> dueEnrichSignals(
  Vault vault,
  VaultIndex index,
  String device,
) async {
  final now = DateTime.now();
  final last = _signalsAt[vault];
  if (last != null && now.difference(last) < const Duration(days: 1)) return [];
  _signalsAt[vault] = now;
  try {
    return await findEnrichSignals(
      vault.storage,
      index,
      device: device,
      now: now,
    );
  } catch (error, stack) {
    // Advisory, like the suggestions: it never stops opening a note.
    AppLog.instance?.record('look for ignored suggestions', error, stack);
    return [];
  }
}

/// Asks the worker for new suggestions; false when the request was not saved.
Future<bool> requestSuggestions(VaultStorage storage) async {
  try {
    await storage.writeText(
      '_system/enrich/run-request.json',
      '${jsonEncode({'requested_at': DateTime.now().toUtc().toIso8601String()})}\n',
    );
    return true;
  } catch (error, stack) {
    AppLog.instance?.record('ask for suggestions', error, stack);
    return false;
  }
}

/// Writes the answers in Incoming one at a time: a second tap while the first
/// is still writing recorded the same accept twice.
class OneAnswerAtATime {
  Completer<void>? _writing;

  /// Runs [action], or calls [onBusy] when another answer is being written.
  /// Without [onBusy] the action takes its turn.
  Future<void> run(
    Future<void> Function() action, {
    void Function()? onBusy,
  }) async {
    while (_writing != null) {
      if (onBusy != null) return onBusy();
      await _writing!.future;
    }
    final writing = _writing = Completer<void>();
    try {
      await action();
    } finally {
      _writing = null;
      writing.complete();
    }
  }
}
