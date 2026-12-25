import 'enrich.dart';
import 'heal_record.dart';
import 'loan.dart' show enrichLoanEntity;
import 'storage.dart';

/// Said with every report: see the SL.4 cause in docs/plans/activity-plan.md.
const learnReportNote =
    'Shown counts from before offers were logged on screen are too high: a row '
    'was written for every offer of a loaded page, seen or not. Those rows '
    'cannot be told apart.';

/// One ISO week. [shown] and [decided] are the offers first shown in it and
/// those of them a person answered since; [medianMinutes] is how long that
/// took. [accepted], [rejected] and [automatic] are what was answered or
/// applied in the week, with or without a shown row. The rest are repairs.
class LearnWeek {
  LearnWeek(this.week);

  final String week;
  int shown = 0;
  int decided = 0;
  int accepted = 0;
  int rejected = 0;
  int automatic = 0;
  double? medianMinutes;
  int repairsApplied = 0;
  int repairsAccepted = 0;
  int repairsDeclined = 0;
  int repairsUndone = 0;

  Map<String, Object?> toJson() => {
    'week': week,
    'shown': shown,
    'decided': decided,
    'accepted': accepted,
    'rejected': rejected,
    'automatic': automatic,
    'median_minutes': medianMinutes,
    'repairs_applied': repairsApplied,
    'repairs_accepted': repairsAccepted,
    'repairs_declined': repairsDeclined,
    'repairs_undone': repairsUndone,
  };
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
  'note': learnReportNote,
  'weeks': [for (final week in weeks) week.toJson()],
};

/// A tab-separated table, one line per week, with [learnReportNote] under it.
String learnReportText(List<LearnWeek> weeks) => [
  if (weeks.isEmpty)
    'Nothing recorded yet.'
  else ...[
    weeks.first.toJson().keys.join('\t'),
    for (final week in weeks)
      week.toJson().values.map((v) => v ?? '-').join('\t'),
  ],
  '',
  learnReportNote,
].join('\n');
