// Feature: healing

/// Repair cards for what only a person can mend: a page without a header, a
/// written password, a page Typst can't compile (SIM.2). The run that looks
/// for them (`heal_report.dart`) writes each one down as a `proposed` row, so
/// every device shows it. Such a card has no edit: it only opens its page, and
/// "Reject" and "Later" work as on every other card.
library;

import 'heal_apply.dart';
import 'heal_checks.dart';
import 'heal_format.dart';
import 'heal_record.dart';
import 'page_format.dart';
import 'storage.dart';

/// Written by the Mac worker while Articles is off and links wait for it.
const articlesOffPath = '_system/enrich/articles-off.json';

/// The most cards read for one look: each one costs reading its page.
const pageCardLimit = 200;

/// A card without an edit for [path]. [source] is the text it was found in,
/// null when the page can't be read. [target] tells two findings of one [check]
/// on a page apart, so a rejected one stays away and a new one is asked about.
HealRecord pageCard({
  required String check,
  required String path,
  required String? source,
  required DateTime now,
  required String device,
  String target = '',
  int? line,
  String? message,
}) => HealRecord.proposed(
  detector: check,
  tier: 2,
  at: now.toIso8601String(),
  device: device,
  subject: path,
  edits: const [],
  shaBefore: source == null ? const {} : {path: healSha(source)},
  evidence: {
    'target': target,
    'problem': check,
    'line': ?line,
    'message': ?message,
    'by': 'heal/1',
  },
);

bool _isOpen(HealRecord row) => row.status == 'proposed' && row.edits.isEmpty;

/// Brings the ledger of [device] up to date with [found]: new cards are added,
/// and an open one that was not found again ends when [lookedAt] says that its
/// check did look at that page. An answered card is never asked again.
Future<void> recordPageCards(
  VaultStorage storage,
  String device,
  List<HealRecord> found, {
  required DateTime now,
  required bool Function(HealRecord open) lookedAt,
}) async {
  final ledger = await loadHealLedger(storage, now: now);
  final ids = {for (final card in found) card.id};
  bool known(HealRecord card) {
    final row = ledger.latest[card.id];
    return row != null &&
        _isOpen(row) &&
        row.shaBefore[card.subject] == card.shaBefore[card.subject];
  }

  // A stopped check writes no new card; its old ones wait, hidden.
  final stopped = stoppedHealChecks(await loadHealChecks(storage));
  await appendHealRecords(storage, device, [
    for (final card in found)
      if (!stopped.contains(card.detector) &&
          !ledger.blocks(card.id) &&
          !known(card))
        card,
    for (final row in ledger.latest.values)
      if (_isOpen(row) && !ids.contains(row.id) && lookedAt(row))
        row.copyWith(
          status: 'outdated',
          at: now.toIso8601String(),
          device: device,
        ),
  ]);
}

/// The open page cards of [ledger], at most [limit]. A card waits for the next
/// run when its page changed since. Pages that another app owns come last.
Future<List<HealRecord>> openPageCards(
  VaultStorage storage,
  HealLedger ledger, {
  required DateTime now,
  required String device,
  int limit = pageCardLimit,
  Set<String> stopped = const {},
}) async {
  // Hidden cards must not use up [limit].
  final open =
      ledger.latest.values
          .where((row) => _isOpen(row) && !stopped.contains(row.detector))
          .toList()
        ..sort((a, b) {
          final owned = (isHealProtectedPath(a.subject) ? 1 : 0).compareTo(
            isHealProtectedPath(b.subject) ? 1 : 0,
          );
          return owned != 0 ? owned : a.subject.compareTo(b.subject);
        });
  final cards = <HealRecord>[];
  if (await storage.exists(articlesOffPath)) {
    final card = pageCard(
      check: 'articles-off',
      path: articlesOffPath,
      source: null,
      now: now,
      device: device,
    );
    if (!ledger.blocks(card.id)) cards.add(card);
  }
  for (final card in open) {
    if (cards.length >= limit) break;
    final path = card.subject;
    String? source;
    try {
      if (!await storage.exists(path)) continue;
      source = await storage.readText(path);
    } on Object {
      // A page that can't be read is what the card says.
    }
    if ((source == null ? null : healSha(source)) != card.shaBefore[path]) {
      continue;
    }
    final fix =
        source != null &&
            card.detector == 'typst-compile-error' &&
            !isHealProtectedPath(path)
        ? await _modelFix(storage, card, source)
        : null;
    cards.add(fix == null || ledger.blocks(fix.id) ? card : fix);
  }
  return cards;
}

/// A worker's proposal for the error on [card], as a card that can be applied.
Future<HealRecord?> _modelFix(
  VaultStorage storage,
  HealRecord card,
  String source,
) async {
  final path = card.subject;
  final finding = (await loadModelFixes(storage, path, source)).firstOrNull;
  final edit = finding == null ? null : formatEdit(path, source, finding);
  return edit == null
      ? null
      : HealRecord.proposed(
          detector: finding!.code,
          tier: 2,
          at: card.at,
          device: card.device,
          subject: path,
          edits: [edit],
          shaBefore: card.shaBefore,
          evidence: {'problem': finding.message, 'by': 'heal/1'},
        );
}
