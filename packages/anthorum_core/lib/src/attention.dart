import 'dart:convert';

import 'enrich.dart';
import 'models.dart';
import 'storage.dart';

const attentionStates = ['new', 'kept', 'acted', 'archived'];

String? attentionOf(NoteRef note) {
  final explicit = note.properties['attention'];
  if (attentionStates.contains(explicit)) return explicit as String;

  final status = note.properties['status'];
  switch (note.kind) {
    case 'screenshot':
      if (status == null || status == 'inbox') return 'new';
      if (['kept', 'acted', 'archived'].contains(status)) {
        return status as String;
      }
    case 'idea':
      if (status == null || status == 'new') return 'new';
      if (status == 'approved') return 'kept';
      if (status == 'archived') return 'archived';
    case 'audio':
      return 'new';
  }
  return null;
}

const decisionsDir = '_system/decisions';

/// Appends [rows] to `_system/decisions/<file>.jsonl` (creating the folder);
/// nothing at all when [rows] is empty.
Future<void> appendDecisions(
  VaultStorage storage,
  String file,
  List<Decision> rows,
) async {
  if (rows.isEmpty) return;
  await storage.createDirectory(decisionsDir);
  await storage.appendBytes(
    '$decisionsDir/$file.jsonl',
    utf8.encode(encodeDecisions(rows)),
  );
}

const redirectDecisionSource = 'redirect';

/// A page (`target`) that keeps the id (`item`) it shares with another page:
/// `anthorum dedupe` left the two for a person to sort out.
const sharedIdDecisionSource = 'shared-id';
const decisionActions = [
  'sent',
  'seen',
  'added-to-today',
  'scheduled',
  'accepted',
  'rejected',
  'dismissed',
  'ignored',
];

class Decision {
  const Decision({
    required this.at,
    required this.device,
    required this.item,
    required this.source,
    required this.action,
    this.target,
    this.context,
    this.origin,
  });

  final String at;
  final String device;
  final String item;
  final String source;
  final String action;
  final String? target;
  final String? context;

  /// Where the suggestion came from (`proposal_origin.dart`).
  final String? origin;

  Map<String, Object?> toJson() => {
    'at': _utc(at),
    'device': device,
    'item': item,
    'source': source,
    'action': action,
    if (target != null) 'target': target,
    if (context != null) 'context': context,
    if (origin != null) 'origin': origin,
  };

  static List<Decision> parseLog(String text) => [
    for (final line in const LineSplitter().convert(text)) ?_tryLine(line),
  ];

  static Decision? _tryLine(String line) {
    try {
      final json = jsonDecode(line) as Map;
      if (!decisionActions.contains(json['action'])) return null;
      return Decision(
        at: json['at'] as String,
        device: json['device'] as String,
        item: json['item'] as String,
        source: json['source'] as String,
        action: json['action'] as String,
        target: json['target'] as String?,
        // Some writers put a map here; the decision counts all the same.
        context: switch (json['context']) {
          final String context => context,
          _ => null,
        },
        origin: json['origin'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// The ledger holds UTC, so rows of devices in other time zones sort by their
/// text. A bare date stays one.
String _utc(String at) => at.contains('T')
    ? DateTime.tryParse(at)?.toUtc().toIso8601String() ?? at
    : at;

String encodeDecisions(List<Decision> rows) =>
    rows.map((row) => jsonEncode(row.toJson())).join('\n') +
    (rows.isEmpty ? '' : '\n');

/// The decisions of all devices. A log that can't be read costs only its own
/// rows and is named to [onUnreadable].
Future<List<Decision>> loadDecisions(
  VaultStorage storage, {
  bool includeEnrichment = true,
  void Function(String path)? onUnreadable,
}) async {
  final decisions = <Decision>[];
  await readLedgers(
    storage,
    decisionsDir,
    (text) => decisions.addAll(Decision.parseLog(text)),
    onUnreadable: onUnreadable,
  );
  if (includeEnrichment) {
    for (final feedback in await loadEnrichFeedback(storage)) {
      decisions.add(
        Decision(
          at: feedback.at,
          device: '',
          item: feedback.note,
          source: 'enrich',
          action: feedback.accepted ? 'accepted' : 'rejected',
          target: feedback.entity,
          context: feedback.surface,
          origin: feedback.origin,
        ),
      );
    }
    for (final feedback in await loadEnrichShown(storage)) {
      decisions.add(
        Decision(
          at: feedback.at,
          device: '',
          item: feedback.note,
          source: 'enrich',
          action: 'seen',
          target: feedback.entity,
          context: feedback.surface,
        ),
      );
    }
  }
  return decisions;
}
