/// What the answers to repair cards say about each check (SL.6): three
/// declines in a row stop its cards until the owner turns it on again.
library;

import 'attention.dart';
import 'heal_record.dart';
import 'learn_report.dart' show isoWeek;
import 'storage.dart';

/// Declines in a row after which a check stops making cards.
const healDeclineLimit = 3;

/// [Decision.source] of "turn this check on again" (`accepted`) and "never ask
/// this here" (`rejected`); [Decision.item] is the check's name.
const healCheckSource = 'heal-check';

class HealCheck {
  int fixed = 0; // applied by itself and kept
  int accepted = 0;
  int declined = 0;
  int undone = 0;

  /// Declines since the last accept, or since it was turned on again.
  int inARow = 0;

  /// The owner said never to ask this kind.
  bool never = false;
  bool get stopped => never || inARow >= healDeclineLimit;
}

/// Every check that [ledger] knows an answer or a repair of. [decisions] holds
/// the [healCheckSource] rows. "Later" is no answer.
Map<String, HealCheck> healChecks(
  HealLedger ledger,
  Iterable<Decision> decisions,
) {
  final turnedOn = <String, DateTime>{};
  final latest = <String, (DateTime, String)>{};
  for (final row in decisions) {
    final at = DateTime.tryParse(row.at);
    if (row.source != healCheckSource || at == null) continue;
    final last = latest[row.item];
    if (last == null || at.isAfter(last.$1)) {
      latest[row.item] = (at, row.action);
    }
    if (row.action != 'accepted') continue;
    final known = turnedOn[row.item];
    if (known == null || at.isAfter(known)) turnedOn[row.item] = at;
  }
  final rows = [
    for (final row in ledger.latest.values)
      if (DateTime.tryParse(row.at) case final at?) (at, row),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final checks = <String, HealCheck>{};
  // One answer to the same repair in many places has one time: it is one no.
  final lastNo = <String, DateTime>{};
  for (final (at, row) in rows) {
    HealCheck check() => checks.putIfAbsent(row.detector, HealCheck.new);
    switch (row.status) {
      case 'applied':
        check().fixed++;
      case 'reverted':
        check().undone++;
      case 'accepted':
        check()
          ..accepted += 1
          ..inARow = 0;
      case 'rejected':
        check().declined++;
        final on = turnedOn[row.detector];
        final sameAnswer = lastNo[row.detector] == at;
        lastNo[row.detector] = at;
        if (!sameAnswer && (on == null || at.isAfter(on))) check().inARow++;
    }
  }
  for (final MapEntry(key: name, value: (_, action)) in latest.entries) {
    if (action == 'rejected') {
      checks.putIfAbsent(name, HealCheck.new).never = true;
    }
  }
  return checks;
}

/// The checks that make no cards now.
Set<String> stoppedHealChecks(Map<String, HealCheck> checks) => {
  for (final MapEntry(:key, :value) in checks.entries)
    if (value.stopped) key,
};

Future<Map<String, HealCheck>> loadHealChecks(VaultStorage storage) async =>
    healChecks(
      await loadHealLedger(storage),
      await loadDecisions(storage, includeEnrichment: false),
    );

/// Turns a stopped check on again, on every device.
Future<void> resumeHealCheck(
  VaultStorage storage,
  String detector, {
  required String device,
  required DateTime now,
}) => _answerHealCheck(storage, detector, 'accepted', device, now);

/// Ends the questions of a check, on every device, until [resumeHealCheck].
Future<void> silenceHealCheck(
  VaultStorage storage,
  String detector, {
  required String device,
  required DateTime now,
}) => _answerHealCheck(storage, detector, 'rejected', device, now);

Future<void> _answerHealCheck(
  VaultStorage storage,
  String detector,
  String action,
  String device,
  DateTime now,
) => appendDecisions(storage, device, [
  Decision(
    at: now.toIso8601String(),
    device: device,
    item: detector,
    source: healCheckSource,
    action: action,
  ),
]);

/// Per ISO week, oldest first: answers to repair cards per check and what was
/// dismissed in Incoming per source. [weeks] counts back from [now]. For
/// `anthorum learn-report`.
Future<List<Map<String, Object?>>> learnCheckWeeks(
  VaultStorage storage, {
  int? weeks,
  DateTime? now,
}) async {
  final byWeek = <String, (Map<String, Map<String, int>>, Map<String, int>)>{};
  (Map<String, Map<String, int>>, Map<String, int>)? week(String at) {
    final time = DateTime.tryParse(at);
    return time == null
        ? null
        : byWeek.putIfAbsent(isoWeek(time), () => ({}, {}));
  }

  for (final row in (await loadHealLedger(storage)).latest.values) {
    final name = switch (row.status) {
      'accepted' => 'accepted',
      'rejected' => 'declined',
      _ => null,
    };
    if (name == null) continue;
    week(row.at)?.$1
        .putIfAbsent(row.detector, () => {'accepted': 0, 'declined': 0})
        .update(name, (n) => n + 1);
  }
  // The same answer can be logged on two devices.
  final dismissed = <(String, String)>{};
  for (final row in await loadDecisions(storage, includeEnrichment: false)) {
    if (row.source == healCheckSource ||
        !const {'rejected', 'dismissed'}.contains(row.action) ||
        !dismissed.add((row.source, row.item))) {
      continue;
    }
    week(row.at)?.$2.update(row.source, (n) => n + 1, ifAbsent: () => 1);
  }
  final from = weeks == null
      ? null
      : isoWeek(
          (now ?? DateTime.now()).subtract(Duration(days: 7 * (weeks - 1))),
        );
  return [
    for (final key in byWeek.keys.toList()..sort())
      if (from == null || key.compareTo(from) >= 0)
        {
          'week': key,
          'repair_checks': byWeek[key]!.$1,
          'dismissed': byWeek[key]!.$2,
        },
  ];
}

/// [learnCheckWeeks] as lines, for the terminal.
String learnCheckText(List<Map<String, Object?>> weeks) => [
  for (final week in weeks) ...[
    for (final MapEntry(:key, :value)
        in (week['repair_checks'] as Map<String, Map<String, int>>).entries)
      '${week['week']}\trepair $key: ${value['accepted']} accepted, '
          '${value['declined']} declined',
    for (final MapEntry(:key, :value)
        in (week['dismissed'] as Map<String, int>).entries)
      '${week['week']}\tdismissed $key: $value',
  ],
].join('\n');
