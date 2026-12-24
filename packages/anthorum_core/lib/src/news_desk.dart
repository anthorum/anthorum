import 'dart:convert';
import 'dart:math';

import 'helper_name.dart';
import 'scanner.dart' show unescapeMarkup;
import 'storage.dart';
import 'table/database_view.dart';
import 'table/table_query.dart';

/// News desk extension: a bot's `news-item` and `channel` records, and the
/// user's decisions sent back through the outbox. Contract:
/// docs/modules/workers/news-desk.md.
///
/// The bot owns its record files (they reach the vault by a one-way copy), so
/// a decision is never written into a record: it is a new file under
/// `_system/outbox/<owner>/`, created once, which the bot applies and then
/// writes the record again with `decision_id`.
const newsItemKind = 'news-item';
const channelKind = 'channel';
const newsDeskSettingsPath = '_system/news-desk.json';

/// What the peek sheet offers for a news item.
const newsItemActions = ['publish', 'queue', 'skip', 'duplicate', 'error'];

/// Corrections of a draft's text: `edit` carries the text, `reopen` brings a
/// skipped or Error draft back as it was.
const newsItemCorrections = ['edit', 'reopen'];

/// The bot refuses a longer post.
const newsDraftMaxLength = 3500;

/// Board columns, in the bot's order.
const newsItemStatuses = ['pending', 'queued', 'published', 'skipped'];
const channelStatuses = [
  'found',
  'watching',
  'trial',
  'active',
  'disabled',
  'rejected',
];

/// Channel roles: several at once, so checkboxes rather than one status.
const channelRoles = ['source', 'monitor', 'archive', 'competitor'];

/// Fields of a channel the user may change (through the outbox).
const channelUserFields = {
  'status',
  ...channelRoles,
  'tags',
  'language',
  'place',
};

final _recordPattern = RegExp(r'^[a-z0-9][a-z0-9._-]{0,79}$');

String newsOutboxDir(String owner) => '_system/outbox/$owner';

/// One user decision on one record.
class NewsDecision {
  const NewsDecision({
    required this.id,
    required this.record,
    required this.kind,
    required this.action,
    required this.at,
    this.fields = const {},
    this.reason,
    this.text,
    this.then,
  });

  final String id;
  final String record;
  final String kind;
  final String action;
  final DateTime at;

  /// Channel `set` only: the changed user fields.
  final Map<String, Object> fields;

  /// `error` only: `typo`, `location` or `other`.
  final String? reason;

  /// `edit` only: the corrected post, without its source line.
  final String? text;

  /// `edit` only: `publish` or `queue` right after the correction.
  final String? then;

  Map<String, Object> toJson() => {
    'schema': 1,
    'id': id,
    'record': record,
    'kind': kind,
    'action': action,
    'at': at.toUtc().toIso8601String(),
    'from': 'tylog',
    if (fields.isNotEmpty) 'fields': fields,
    'reason': ?reason,
    'text': ?text,
    'then': ?then,
  };

  static NewsDecision? fromJson(Object? json) {
    if (json is! Map ||
        json['schema'] != 1 ||
        json['id'] is! String ||
        json['record'] is! String ||
        json['action'] is! String) {
      return null;
    }
    final at = DateTime.tryParse('${json['at']}');
    if (at == null) return null;
    final fields = json['fields'];
    return NewsDecision(
      id: json['id'] as String,
      record: json['record'] as String,
      kind: '${json['kind']}',
      action: json['action'] as String,
      at: at,
      fields: fields is Map
          ? {
              for (final e in fields.entries)
                if (e.value is String || e.value is List)
                  '${e.key}': e.value is List
                      ? [for (final v in e.value as List) '$v']
                      : e.value as Object,
            }
          : const {},
      reason: json['reason'] is String ? json['reason'] as String : null,
      text: json['text'] is String ? json['text'] as String : null,
      then: json['then'] is String ? json['then'] as String : null,
    );
  }
}

/// Why a draft is an error, for the `error` action.
const newsErrorReasons = ['typo', 'location', 'other'];

/// Whether the Publish button posts at once (`now`) or queues (default).
Future<String> newsPublishMode(VaultStorage storage) async {
  try {
    final json = jsonDecode(await storage.readText(newsDeskSettingsPath));
    if (json is Map && json['publish'] == 'now') return 'now';
  } on Object {
    // Missing or unreadable: the safe default.
  }
  return 'queue';
}

Future<void> setNewsPublishMode(VaultStorage storage, String mode) =>
    storage.writeText(
      newsDeskSettingsPath,
      '${jsonEncode({'publish': mode == 'now' ? 'now' : 'queue'})}\n',
    );

/// The outbox action a peek button writes: Publish follows the setting.
String newsOutboxAction(String button, String publishMode) =>
    button == 'publish' && publishMode != 'now' ? 'queue' : button;

/// Writes one decision for [owner]'s [record] and returns it.
Future<NewsDecision> writeNewsDecision(
  VaultStorage storage, {
  required String owner,
  required String record,
  required String kind,
  required String action,
  Map<String, Object> fields = const {},
  String? reason,
  String? text,
  String? then,
  DateTime? now,
  Random? random,
}) async {
  if (!_recordPattern.hasMatch(owner) || !_recordPattern.hasMatch(record)) {
    throw FormatException('Invalid owner or record', '$owner/$record');
  }
  final valid = switch (kind) {
    newsItemKind =>
      action == 'edit'
          ? text != null &&
                text.trim().isNotEmpty &&
                text.length <= newsDraftMaxLength &&
                const {null, 'publish', 'queue'}.contains(then)
          : text == null &&
                then == null &&
                (newsItemActions.contains(action) || action == 'reopen'),
    channelKind =>
      action == 'set' &&
          fields.isNotEmpty &&
          fields.keys.every(channelUserFields.contains),
    _ => false,
  };
  if (!valid ||
      (reason != null &&
          (action != 'error' || !newsErrorReasons.contains(reason)))) {
    throw FormatException('Invalid decision', '$kind $action $reason');
  }
  final rng = random ?? Random.secure();
  final id = [
    for (var i = 0; i < 16; i++)
      rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  final at = (now ?? DateTime.now()).toUtc();
  final decision = NewsDecision(
    id: id,
    record: record,
    kind: kind,
    action: action,
    at: at,
    fields: fields,
    reason: reason,
    text: text,
    then: then,
  );
  final stamp = at
      .toIso8601String()
      .replaceAll(RegExp(r'[-:]'), '')
      .substring(0, 15);
  final dir = newsOutboxDir(owner);
  await storage.createDirectory(dir);
  await storage.writeText(
    '$dir/$stamp-$id.json',
    '${jsonEncode(decision.toJson())}\n',
  );
  return decision;
}

/// Every readable decision in [owner]'s outbox, oldest first.
Future<List<NewsDecision>> readNewsDecisions(
  VaultStorage storage,
  String owner,
) async {
  final dir = newsOutboxDir(owner);
  if (!await storage.exists(dir)) return const [];
  final decisions = <NewsDecision>[];
  for (final entry in await storage.list(path: dir)) {
    if (!entry.path.endsWith('.json')) continue;
    try {
      final decision = NewsDecision.fromJson(
        jsonDecode(await storage.readText(entry.path)),
      );
      if (decision != null) decisions.add(decision);
    } on Object {
      // A half-synced file: read it on the next refresh.
    }
  }
  return decisions..sort((a, b) => a.at.compareTo(b.at));
}

/// The newest decision per record that the bot has not applied yet: the
/// record's `decision_id` differs and, for a news item, it is still pending
/// (a correction can also wait on a queued or skipped one).
Map<String, NewsDecision> waitingNewsDecisions(
  List<NewsDecision> decisions,
  Map<String, Map<String, Object?>> recordProperties,
) {
  final waiting = <String, NewsDecision>{};
  for (final decision in decisions) {
    final props = recordProperties[decision.record];
    if (props == null) continue;
    final applied =
        props['decision_id'] == decision.id ||
        (decision.kind == newsItemKind &&
            props['status'] != 'pending' &&
            !(props['status'] != 'published' &&
                newsItemCorrections.contains(decision.action)));
    if (applied) {
      waiting.remove(decision.record);
    } else {
      waiting[decision.record] = decision;
    }
  }
  return waiting;
}

/// The saved views a News desk database starts with (plan D9).
DatabaseViews newsDeskViews(String kind) {
  DatabaseView view(
    String id,
    String name,
    ViewLayout layout, {
    RowFilter? filter,
    String? group,
    String sort = '',
  }) => DatabaseView(
    id: id,
    name: name,
    layout: layout,
    filter: filter,
    group: group,
    sort: [if (sort.isNotEmpty) SortKey(sort, ascending: false)],
  );
  FilterCondition equals(String field, String value) =>
      FilterCondition(field, FilterOp.equals, value);
  return DatabaseViews(switch (kind) {
    channelKind => [
      view(
        'review',
        'To review',
        ViewLayout.cards,
        filter: equals('status', 'found'),
      ),
      view('board', 'By status', ViewLayout.board, group: 'status'),
      view(
        'sources',
        'Sources',
        ViewLayout.table,
        filter: equals('source', 'true'),
      ),
      view(
        'monitored',
        'Monitored',
        ViewLayout.table,
        filter: equals('monitor', 'true'),
      ),
      view(
        'archive',
        'Archive',
        ViewLayout.table,
        filter: equals('archive', 'true'),
      ),
      view(
        'trial',
        'Trial',
        ViewLayout.cards,
        filter: equals('status', 'trial'),
      ),
      view('platform', 'By platform', ViewLayout.board, group: 'platform'),
      view('all', 'All', ViewLayout.table),
    ],
    _ => [
      view(
        'pending',
        'To decide',
        ViewLayout.cards,
        filter: equals('status', 'pending'),
        sort: 'drafted_at',
      ),
      view(
        'board',
        'By status',
        ViewLayout.board,
        group: 'status',
        sort: 'drafted_at',
      ),
      view('all', 'All', ViewLayout.table, sort: 'drafted_at'),
    ],
  });
}

/// A channel's user fields sent after the last decision the bot applied
/// (its `decision_id`), merged oldest first: what the screen shows until the
/// bot writes the record again.
Map<String, Object> pendingChannelFields(
  List<NewsDecision> decisions,
  String record,
  Map<String, Object?> properties,
) {
  final pending = <String, Object>{};
  for (final decision in decisions) {
    if (decision.record != record || decision.kind != channelKind) continue;
    if (decision.id == properties['decision_id']) {
      pending.clear();
    } else {
      pending.addAll(decision.fields);
    }
  }
  return pending;
}

final _headerEnd = RegExp(r'^\)[ \t]*\r?\n', multiLine: true);
final _longUrl = RegExp(r'https?://([^\s/]+)/\S{30,}');

/// The draft a bot wrote in a news-item record, as plain text: without the
/// note header and the copied source article, and with long links shortened to
/// their site (the Link field has the whole address).
String newsDraftText(String source) =>
    _draft(source).replaceAllMapped(_longUrl, (m) => '${m[1]}/…').trim();

final _sourceLine = RegExp(r'\n\s*[^\n:]{1,20}: https?://\S+$');

/// The part of the draft the user corrects: without its last line, the source
/// link, which the bot keeps.
String newsDraftBody(String source) =>
    _draft(source).trim().replaceFirst(_sourceLine, '').trim();

String _draft(String source) {
  final header = hasNoteHeader(source)
      ? _headerEnd.firstMatch(source)?.end ?? 0
      : 0;
  return unescapeMarkup(
    source
        .substring(header)
        .split(RegExp(r'^=+ Source\s*$', multiLine: true))
        .first,
  );
}
