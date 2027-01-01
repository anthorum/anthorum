/// The ledgers of what the user answered to link offers.
library;

import 'dart:async';
import 'dart:convert';

import 'storage.dart';
import 'values.dart';

const enrichFeedbackDir = '_system/enrich/feedback';

const enrichIgnoreEntity = 'mention:ignore';

/// [EnrichFeedback.signal]: the owner forgot what was learned about this name
/// and page (`lessons.dart`), and took that back.
const enrichForgotten = 'forgotten';

const enrichRecalled = 'recalled';

const _signals = {enrichForgotten, enrichRecalled};

const _bulkKey = #enrichBulk;

/// Runs [body], in which one tap answers for many places at once: the rows
/// written meanwhile carry [EnrichFeedback.bulk].
Future<T> answeredInBulk<T>(Future<T> Function() body) =>
    runZoned(body, zoneValues: {_bulkKey: true});

/// Whether this runs inside [answeredInBulk].
bool get answeringInBulk => Zone.current[_bulkKey] == true;

/// One answer in the per-device feedback ledger. The ledger is append-only and
/// per device, so sync never has to merge it.
///
/// Vaults from 0.52.0 and older also hold rows that nobody answered: `ignored` and
/// `removed` here, `shown` in `_system/enrich/shown/`. They stay in the files
/// and are skipped: only an answer teaches.
class EnrichFeedback {
  const EnrichFeedback({
    required this.surface,
    required this.entity,
    required this.accepted,
    required this.note,
    required this.at,
    this.context = const [],
    this.proposedBy,
    this.confidence,
    this.reviewed,
    this.signal,
    this.linked = false,
    this.origin,
    this.bulk,
  });

  final String surface;
  final String entity;
  final bool accepted;

  /// [enrichForgotten] or [enrichRecalled], which cancel and restore answers.
  /// Null for an answer.
  final String? signal;

  /// An accept that wrote its link into the note, so the note itself says
  /// whether it still mentions the page.
  final bool linked;

  /// Where the suggestion came from (`proposal_origin.dart`); null in rows
  /// written before it was recorded.
  final String? origin;

  /// True for a yes given with others in one tap, false for one given by
  /// itself; null in rows written before it was recorded.
  final bool? bulk;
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
    'decision': signal ?? (accepted ? 'accept' : 'reject'),
    'surface': surface,
    'entity': entity,
    'note': note,
    'context': context,
    if (proposedBy != null) 'proposed_by': proposedBy,
    if (confidence != null) 'confidence': confidence,
    if (reviewed != null) 'reviewed': reviewed,
    if (linked) 'linked': true,
    if (origin != null) 'origin': origin,
    if (bulk != null) 'bulk': bulk,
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
      if (signal == null && !['accept', 'reject'].contains(decision)) {
        return null;
      }
      return EnrichFeedback(
        surface: json['surface'] as String,
        entity: json['entity'] as String,
        accepted: json['decision'] == 'accept',
        note: json['note'] as String? ?? '',
        at: json['at'] as String? ?? '',
        context: stringList(json['context']),
        proposedBy: json['proposed_by'] as String?,
        confidence: (json['confidence'] as num?)?.toDouble(),
        reviewed: json['reviewed'] as String?,
        signal: signal,
        linked: json['linked'] == true,
        origin: json['origin'] as String?,
        bulk: json['bulk'] == null ? null : json['bulk'] == true,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Reads device ledgers with the app's best-effort handling of unavailable files.
/// Decisions only; the rows that cancel them are in [loadEnrichForgotten].
Future<List<EnrichFeedback>> loadEnrichFeedback(VaultStorage storage) =>
    _loadEnrichLedger(storage, (event) => event.signal == null);

/// The rows that cancel or restore answers; `loadEnrichLessons` applies them.
Future<List<EnrichFeedback>> loadEnrichForgotten(VaultStorage storage) =>
    _loadEnrichLedger(storage, (event) => event.signal != null);

Future<List<EnrichFeedback>> _loadEnrichLedger(
  VaultStorage storage,
  bool Function(EnrichFeedback event) keep,
) async {
  final events = <EnrichFeedback>[];
  await readLedgers(
    storage,
    enrichFeedbackDir,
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
