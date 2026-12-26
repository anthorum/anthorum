/// The ledgers of what the user answered to link offers.
library;

import 'dart:convert';

import 'storage.dart';
import 'values.dart';

const enrichFeedbackDir = '_system/enrich/feedback';

const enrichShownDir = '_system/enrich/shown';

const enrichIgnoreEntity = 'mention:ignore';

/// [EnrichFeedback.signal]: an offer that stood on the screen and got no
/// answer for a week.
const enrichIgnored = 'ignored';

/// [EnrichFeedback.signal]: an accepted link that is gone from its note while
/// the words are still there.
const enrichRemoved = 'removed';

/// [EnrichFeedback.signal]: the owner forgot what was learned about this name
/// and page (`lessons.dart`), and took that back.
const enrichForgotten = 'forgotten';

const enrichRecalled = 'recalled';

const _signals = {
  enrichIgnored,
  enrichRemoved,
  enrichForgotten,
  enrichRecalled,
};

/// One display or user decision in the per-device shown or feedback ledger.
/// The ledger is append-only and per device, so sync never has to merge it.
class EnrichFeedback {
  const EnrichFeedback({
    required this.surface,
    required this.entity,
    required this.accepted,
    required this.note,
    required this.at,
    this.context = const [],
    this.shown = false,
    this.proposedBy,
    this.confidence,
    this.reviewed,
    this.signal,
    this.onScreen = false,
    this.linked = false,
    this.origin,
  });

  final String surface;
  final String entity;
  final bool accepted;
  final bool shown;

  /// [enrichIgnored] or [enrichRemoved]: noticed by the app, not answered by
  /// the user, so weaker than a reject. [enrichForgotten] and
  /// [enrichRecalled] cancel answers. Null for a decision or a display.
  final String? signal;

  /// A display that was really on the screen. Rows without it, from before
  /// 25 Dec 2026, were also written for offers nobody saw.
  final bool onScreen;

  /// An accept that wrote its link into the note, so a missing link later
  /// means that someone took it out.
  final bool linked;

  /// Where the suggestion came from (`proposal_origin.dart`); null in rows
  /// written before it was recorded.
  final String? origin;
  final String note;
  final String at;

  /// The features ([enrichFeatures]) the note had when the user decided.
  final List<String> context;
  final String? proposedBy;
  final double? confidence;

  /// The [EnrichMentions.requestSha] of the record this decision was made on,
  /// so a later re-extraction cannot change what the user reviewed.
  final String? reviewed;

  Map<String, Object?> toJson() => {
    'at': at,
    'decision': signal ?? (shown ? 'shown' : (accepted ? 'accept' : 'reject')),
    'surface': surface,
    'entity': entity,
    'note': note,
    'context': context,
    if (proposedBy != null) 'proposed_by': proposedBy,
    if (confidence != null) 'confidence': confidence,
    if (reviewed != null) 'reviewed': reviewed,
    if (onScreen) 'on_screen': true,
    if (linked) 'linked': true,
    if (origin != null) 'origin': origin,
  };

  /// Skips malformed lines: one bad line must not discard the ledger.
  static List<EnrichFeedback> parseLedger(String text) => [
    for (final line in const LineSplitter().convert(text)) ?_tryLine(line),
  ];

  static EnrichFeedback? _tryLine(String line) {
    try {
      final json = jsonDecode(line) as Map;
      final decision = json['decision'];
      final signal = _signals.contains(decision) ? decision as String : null;
      if (signal == null && !['accept', 'reject', 'shown'].contains(decision)) {
        return null;
      }
      return EnrichFeedback(
        surface: json['surface'] as String,
        entity: json['entity'] as String,
        accepted: json['decision'] == 'accept',
        shown: json['decision'] == 'shown',
        note: json['note'] as String? ?? '',
        at: json['at'] as String? ?? '',
        context: stringList(json['context']),
        proposedBy: json['proposed_by'] as String?,
        confidence: (json['confidence'] as num?)?.toDouble(),
        reviewed: json['reviewed'] as String?,
        signal: signal,
        onScreen: json['on_screen'] == true,
        linked: json['linked'] == true,
        origin: json['origin'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Reads device ledgers with the app's best-effort handling of unavailable files.
/// Decisions only: what the app noticed by itself is in [loadEnrichSignals],
/// so nothing takes an ignored offer for a reject.
Future<List<EnrichFeedback>> loadEnrichFeedback(VaultStorage storage) =>
    _loadEnrichLedger(
      storage,
      enrichFeedbackDir,
      (event) => !event.shown && event.signal == null,
    );

/// Ignored offers and removed links from the feedback ledgers. Older apps
/// skip these rows.
Future<List<EnrichFeedback>> loadEnrichSignals(VaultStorage storage) =>
    _loadEnrichLedger(
      storage,
      enrichFeedbackDir,
      (event) => event.signal == enrichIgnored || event.signal == enrichRemoved,
    );

/// The rows that cancel or restore answers; `loadEnrichLessons` applies them.
Future<List<EnrichFeedback>> loadEnrichForgotten(VaultStorage storage) =>
    _loadEnrichLedger(
      storage,
      enrichFeedbackDir,
      (event) =>
          event.signal == enrichForgotten || event.signal == enrichRecalled,
    );

/// Reads displays separately so older apps only see decisions in feedback.
Future<List<EnrichFeedback>> loadEnrichShown(VaultStorage storage) =>
    _loadEnrichLedger(storage, enrichShownDir, (event) => event.shown);

Future<List<EnrichFeedback>> _loadEnrichLedger(
  VaultStorage storage,
  String directory,
  bool Function(EnrichFeedback event) keep,
) async {
  final events = <EnrichFeedback>[];
  await readLedgers(
    storage,
    directory,
    (text) => events.addAll(EnrichFeedback.parseLedger(text).where(keep)),
  );
  return events;
}

/// Gives the text of each `.jsonl` log in [directory] to [add]. One log that
/// can't be read does not hide the others.
Future<void> readLedgers(
  VaultStorage storage,
  String directory,
  void Function(String text) add, {
  void Function(String path)? onUnreadable,
}) async {
  final List<VaultStorageEntry> files;
  try {
    files = await storage.list(path: directory);
  } catch (_) {
    // No folder yet: nothing was decided.
    return;
  }
  for (final file in files) {
    if (file.isDirectory || !file.path.endsWith('.jsonl')) continue;
    try {
      add(await storage.readText(file.path));
    } catch (_) {
      onUnreadable?.call(file.path);
    }
  }
}
