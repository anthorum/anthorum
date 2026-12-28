import 'agent_facts.dart' show factDecisionsPath, parseFactDecisions;
import 'attention.dart';
import 'enrich.dart';
import 'heal_record.dart';
import 'loan.dart' show enrichLoanEntity;
import 'proposal_origin.dart';
import 'storage.dart';

/// One ISO week. [accepted], [rejected] and [automatic] are the offers that
/// were answered or applied in it. [byOrigin] splits the answers on every kind
/// of suggestion, also those outside the link ledger. The rest are repairs.
class LearnWeek {
  LearnWeek(this.week);

  final String week;
  int accepted = 0;
  int rejected = 0;
  int automatic = 0;

  /// origin -> accepted, rejected, automatic.
  final Map<String, Map<String, int>> byOrigin = {};
  int repairsApplied = 0;
  int repairsAccepted = 0;
  int repairsDeclined = 0;
  int repairsUndone = 0;

  /// Share of the answers that were a yes, or null without an answer.
  double? get acceptRate => accepted + rejected == 0
      ? null
      : (accepted / (accepted + rejected) * 100).round() / 100;

  Map<String, Object?> toJson() => {
    'week': week,
    'accepted': accepted,
    'rejected': rejected,
    'automatic': automatic,
    'accept_rate': acceptRate,
    'repairs_applied': repairsApplied,
    'repairs_accepted': repairsAccepted,
    'repairs_declined': repairsDeclined,
    'repairs_undone': repairsUndone,
    'by_origin': byOrigin,
  };
}

/// `2026-W01` for the ISO week of [at] in UTC.
String isoWeek(DateTime at) {
  final utc = at.toUtc();
  final thursday = DateTime.utc(utc.year, utc.month, utc.day + 4 - utc.weekday);
  final week = thursday.difference(DateTime.utc(thursday.year)).inDays ~/ 7 + 1;
  return '${thursday.year}-W${'$week'.padLeft(2, '0')}';
}

/// One offer: the note and the words. Not the entity, which the user can change
/// before accepting. A new page is proposed for many notes, so its entity alone
/// names it.
String _offer(EnrichFeedback row) {
  final entity = row.entity;
  if (entity.startsWith('proposed:')) return entity;
  final kind = entity.startsWith('tag:')
      ? 'tag'
      : entity.startsWith('marker:')
      ? 'marker'
      : entity == enrichLoanEntity
      ? 'loan'
      : 'link';
  return '${row.note}\n$kind\n${enrichKey(row.surface)}';
}

/// Each offer's first row, by time.
Map<String, (DateTime, EnrichFeedback)> _first(Iterable<EnrichFeedback> rows) {
  final first = <String, (DateTime, EnrichFeedback)>{};
  for (final row in rows) {
    final at = DateTime.tryParse(row.at);
    if (at == null) continue;
    final key = _offer(row);
    if (first[key] case (final seen, _) when !at.isBefore(seen)) continue;
    first[key] = (at, row);
  }
  return first;
}

/// Weekly numbers from the feedback, decision and repair ledgers, oldest first.
/// Weeks with nothing are left out. [weeks] keeps the last so many weeks,
/// counted back from [now]. Reads only.
Future<List<LearnWeek>> learnReport(
  VaultStorage storage, {
  int? weeks,
  DateTime? now,
}) async {
  final feedback = await loadEnrichFeedback(storage);
  // 'user' is a link removed by hand: no offer was answered.
  final person = _first(
    feedback.where((r) => r.proposedBy != 'auto' && r.proposedBy != 'user'),
  );
  final automatic = _first(
    feedback.where((r) => r.proposedBy == 'auto' && r.accepted),
  );

  final byWeek = <String, LearnWeek>{};
  LearnWeek week(DateTime at) =>
      byWeek.putIfAbsent(isoWeek(at), () => LearnWeek(isoWeek(at)));

  for (final (at, event) in person.values) {
    event.accepted ? week(at).accepted++ : week(at).rejected++;
  }
  for (final (at, _) in automatic.values) {
    week(at).automatic++;
  }
  void origin(DateTime at, String origin, String answer) {
    final counts = week(at).byOrigin[origin] ??= {
      'accepted': 0,
      'rejected': 0,
      'automatic': 0,
    };
    counts[answer] = counts[answer]! + 1;
  }

  for (final (at, row) in [...person.values, ...automatic.values]) {
    origin(
      at,
      row.origin ?? unknownOrigin,
      row.proposedBy == 'auto'
          ? 'automatic'
          : row.accepted
          ? 'accepted'
          : 'rejected',
    );
  }
  for (final row in await loadDecisions(storage, includeEnrichment: false)) {
    final at = DateTime.tryParse(row.at);
    final answer = switch (row.action) {
      'accepted' when row.context == 'auto' => 'automatic',
      'accepted' || 'added-to-today' || 'scheduled' => 'accepted',
      'rejected' || 'dismissed' => 'rejected',
      _ => null,
    };
    // `accepted` from an agent's own log is a task it wrote itself, before
    // SL.8 gave that row a name of its own: nobody said yes to it.
    // A redirect is a note's new address, not an answer.
    if (at == null ||
        answer == null ||
        row.source == 'mcp' ||
        row.source == redirectDecisionSource) {
      continue;
    }
    origin(at, decisionOrigin(row), answer);
  }
  final facts = await storage.exists(factDecisionsPath)
      ? await storage.readText(factDecisionsPath)
      : '';
  for (final row in parseFactDecisions(facts)) {
    final at = DateTime.tryParse(row.at);
    if (at == null || row.decision == 'superseded') continue;
    origin(
      at,
      agentOrigin,
      row.decision == 'accepted' ? 'accepted' : 'rejected',
    );
  }

  final counted = <(String, String, String)>{};
  if (await storage.exists(healDir)) {
    for (final entry in await storage.list(path: healDir)) {
      if (entry.isDirectory || !entry.path.endsWith('.jsonl')) continue;
      for (final record in parseHealLog(await storage.readText(entry.path))) {
        final at = DateTime.tryParse(record.at);
        if (at == null) continue;
        final repair = switch (record.status) {
          'applied' ||
          'accepted' ||
          'rejected' ||
          'reverted' => counted.add((record.id, record.status, record.at)),
          _ => false,
        };
        if (!repair) continue;
        switch (record.status) {
          case 'applied':
            week(at).repairsApplied++;
          case 'accepted':
            week(at).repairsAccepted++;
          case 'rejected':
            week(at).repairsDeclined++;
          case 'reverted':
            week(at).repairsUndone++;
        }
      }
    }
  }

  if (weeks != null) {
    final from = isoWeek(
      (now ?? DateTime.now()).subtract(Duration(days: 7 * (weeks - 1))),
    );
    byWeek.removeWhere((key, _) => key.compareTo(from) < 0);
  }
  return byWeek.values.toList()..sort((a, b) => a.week.compareTo(b.week));
}

Map<String, Object?> learnReportJson(List<LearnWeek> weeks) => {
  'weeks': [for (final week in weeks) week.toJson()],
};

String _cell(Object? value) => switch (value) {
  null => '-',
  final Map<String, Map<String, int>> origins =>
    origins.isEmpty
        ? '-'
        : [
            for (final MapEntry(:key, value: n) in origins.entries)
              '$key ${n['accepted']}/${n['rejected']}/${n['automatic']}',
          ].join(', '),
  _ => '$value',
};

/// A tab-separated table, one line per week.
String learnReportText(List<LearnWeek> weeks) => [
  if (weeks.isEmpty)
    'Nothing recorded yet.'
  else ...[
    weeks.first.toJson().keys.join('\t'),
    for (final week in weeks) week.toJson().values.map(_cell).join('\t'),
    'by_origin: accepted/rejected/automatic',
  ],
].join('\n');
