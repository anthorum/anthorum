import 'dart:math';

import 'agent_facts.dart' show factDecisionsPath, parseFactDecisions;
import 'attention.dart';
import 'enrich.dart';
import 'heal_record.dart';
import 'loan.dart' show enrichLoanEntity;
import 'proposal_origin.dart';
import 'storage.dart';

/// Said with every report: see the SL.4 cause in docs/plans/activity-plan.md.
const learnReportNote =
    'Shown counts from before offers were logged on screen are too high: a row '
    'was written for every offer of a loaded page, seen or not. Those rows '
    'cannot be told apart.';

/// Above this share of accepts, over [recheckWeeks] weeks and at least
/// [recheckMinimum] answers, yes may have become a habit.
const recheckRate = 0.9;
const recheckWeeks = 4;
const recheckMinimum = 20;

/// How many accepted links to look at again.
const recheckSample = 10;

/// One ISO week. [shown] and [decided] are the offers first shown in it and
/// those of them a person answered since; [medianMinutes] is how long that
/// took. [accepted], [rejected] and [automatic] are what was answered or
/// applied in the week, with or without a shown row. [ignored] and [removed]
/// are what the app noticed in the week (`enrich_signals.dart`). [byOrigin]
/// splits the answers on every kind of suggestion, also those outside the
/// link ledger. The rest are repairs.
class LearnWeek {
  LearnWeek(this.week);

  final String week;
  int shown = 0;
  int decided = 0;
  int accepted = 0;
  int rejected = 0;
  int automatic = 0;
  int ignored = 0;
  int removed = 0;

  /// origin -> accepted, rejected, automatic.
  final Map<String, Map<String, int>> byOrigin = {};
  double? medianMinutes;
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
    'shown': shown,
    'decided': decided,
    'accepted': accepted,
    'rejected': rejected,
    'automatic': automatic,
    'accept_rate': acceptRate,
    'ignored': ignored,
    'removed': removed,
    'median_minutes': medianMinutes,
    'repairs_applied': repairsApplied,
    'repairs_accepted': repairsAccepted,
    'repairs_declined': repairsDeclined,
    'repairs_undone': repairsUndone,
    'by_origin': byOrigin,
  };
}

/// The alarm: too many yeses in a row to trust them unseen, with [sample]
/// accepted links to look at again. A link accepted by the app itself can be
/// in the sample; nobody has looked at those at all.
class LearnRecheck {
  const LearnRecheck(this.accepted, this.answered, this.sample);

  final int accepted;
  final int answered;
  final List<EnrichFeedback> sample;

  String get line =>
      'Check again: $accepted of $answered answers in the last $recheckWeeks '
      'weeks were a yes (${(accepted / answered * 100).round()}%).'
      '${switch (sample.length) {
        0 => '',
        1 => ' Is this link right?',
        final count => ' Are these $count links right?',
      }}';

  Map<String, Object?> toJson() => {
    'accepted': accepted,
    'answered': answered,
    'weeks': recheckWeeks,
    'message': line,
    'sample': [
      for (final row in sample)
        {
          'note': row.note,
          'surface': row.surface,
          'entity': row.entity,
          'automatic': row.proposedBy == 'auto',
        },
    ],
  };
}

/// Null while the accept rate is healthy or there are too few answers. The
/// sample stays the same within a week, so two readers check the same links.
Future<LearnRecheck?> learnRecheck(
  VaultStorage storage, {
  DateTime? now,
}) async {
  final until = now ?? DateTime.now();
  final from = until.subtract(const Duration(days: 7 * recheckWeeks));
  final feedback = await loadEnrichFeedback(storage);
  final recent = [
    for (final (at, row) in _first(
      feedback.where((r) => r.proposedBy != 'user'),
    ).values)
      if (at.isAfter(from) && !at.isAfter(until)) row,
  ];
  final answers = recent.where((r) => r.proposedBy != 'auto');
  final accepted = answers.where((r) => r.accepted).length;
  if (answers.length < recheckMinimum ||
      accepted / answers.length <= recheckRate) {
    return null;
  }
  // Links only: a tag or a filed line is easy to see and to undo.
  final links = [
    for (final row in recent)
      if (row.accepted && _offer(row).contains('\nlink\n')) row,
  ]..sort((a, b) => _offer(a).compareTo(_offer(b)));
  links.shuffle(
    Random(isoWeek(until).codeUnits.fold(0, (a, b) => a! * 31 + b)),
  );
  return LearnRecheck(
    accepted,
    answers.length,
    links.take(recheckSample).toList(),
  );
}

/// `2026-W01` for the ISO week of [at] in UTC.
String isoWeek(DateTime at) {
  final utc = at.toUtc();
  final thursday = DateTime.utc(utc.year, utc.month, utc.day + 4 - utc.weekday);
  final week = thursday.difference(DateTime.utc(thursday.year)).inDays ~/ 7 + 1;
  return '${thursday.year}-W${'$week'.padLeft(2, '0')}';
}

/// The same offer in the shown and the feedback ledger: the note and the
/// words. Not the entity, which the user can change before accepting. A new
/// page is proposed for many notes, so its entity alone names it.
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

/// Weekly numbers from the shown, feedback and repair ledgers, oldest first.
/// Weeks with nothing are left out. [weeks] keeps the last so many weeks,
/// counted back from [now]. Reads only.
Future<List<LearnWeek>> learnReport(
  VaultStorage storage, {
  int? weeks,
  DateTime? now,
}) async {
  final feedback = await loadEnrichFeedback(storage);
  final shown = _first(await loadEnrichShown(storage));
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

  final waits = <String, List<double>>{};
  for (final MapEntry(:key, value: (at, _)) in shown.entries) {
    final row = week(at)..shown += 1;
    if (person[key] case (final answered, _) when !answered.isBefore(at)) {
      row.decided++;
      (waits[row.week] ??= []).add(answered.difference(at).inSeconds / 60);
    }
  }
  for (final (at, event) in person.values) {
    event.accepted ? week(at).accepted++ : week(at).rejected++;
  }
  for (final (at, _) in automatic.values) {
    week(at).automatic++;
  }
  for (final MapEntry(:key, value: minutes) in waits.entries) {
    minutes.sort();
    final middle = minutes.length ~/ 2;
    final median = minutes.length.isOdd
        ? minutes[middle]
        : (minutes[middle - 1] + minutes[middle]) / 2;
    byWeek[key]!.medianMinutes = (median * 10).round() / 10;
  }

  final signals = <(String, String)>{};
  for (final row in await loadEnrichSignals(storage)) {
    final at = DateTime.tryParse(row.at);
    if (at == null || !signals.add(('${row.signal}', _offer(row)))) continue;
    row.signal == enrichIgnored ? week(at).ignored++ : week(at).removed++;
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

Map<String, Object?> learnReportJson(
  List<LearnWeek> weeks, {
  LearnRecheck? recheck,
}) => {
  'note': learnReportNote,
  'recheck': recheck?.toJson(),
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

/// A tab-separated table, one line per week, with the alarm and
/// [learnReportNote] under it.
String learnReportText(List<LearnWeek> weeks, {LearnRecheck? recheck}) => [
  if (weeks.isEmpty)
    'Nothing recorded yet.'
  else ...[
    weeks.first.toJson().keys.join('\t'),
    for (final week in weeks) week.toJson().values.map(_cell).join('\t'),
    'by_origin: accepted/rejected/automatic',
  ],
  if (recheck != null) ...[
    '',
    recheck.line,
    for (final row in recheck.sample)
      '- ${row.note}: "${row.surface}" -> ${row.entity}'
          '${row.proposedBy == 'auto' ? ' (automatic)' : ''}',
  ],
  '',
  learnReportNote,
].join('\n');
