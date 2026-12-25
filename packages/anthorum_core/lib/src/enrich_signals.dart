/// What the user says without answering (SL.3): an offer left alone for a
/// week, and an accepted link that was taken out of its note again. Both are
/// rows in the feedback ledger, weaker than a reject.
library;

import 'enrich.dart';
import 'helper_name.dart';
import 'lessons.dart';
import 'loan.dart' show enrichLoanEntity;
import 'models.dart';
import 'scanner.dart';
import 'storage.dart';
import 'values.dart';

/// How long an offer may wait before silence counts as an answer.
const enrichIgnoredAfter = Duration(days: 7);

/// How long a link must have been accepted before its absence counts: a page
/// that is still being written or synced says nothing.
const enrichRemovedAfter = Duration(days: 1);

/// New signals from [device]'s own ledgers, not yet written. Each device
/// reads only its own, so two devices never report the same thing.
///
/// Ignored: the offer was on the screen, is still open, and the user answered
/// something else after seeing it; a week without the app says nothing.
/// Removed: the accept wrote a link, the page it names still exists, the link
/// is gone and the words stand in the note as plain text.
Future<List<EnrichFeedback>> findEnrichSignals(
  VaultStorage storage,
  VaultIndex index, {
  required String device,
  required DateTime now,
}) async {
  final all = await _own(storage, '$enrichFeedbackDir/$device.jsonl');
  final shown = await _own(storage, '$enrichShownDir/$device.jsonl');
  // An offer may have been answered on another device.
  final decisions = await loadEnrichFeedback(storage);
  final at = now.toUtc().toIso8601String();
  final sources = <String, String?>{};
  Future<String?> source(String path) async {
    if (sources.containsKey(path)) return sources[path];
    String? text;
    try {
      if (await storage.exists(path)) text = await storage.readText(path);
    } catch (_) {
      // An unreadable note says nothing.
    }
    return sources[path] = text;
  }

  EnrichFeedback signal(EnrichFeedback row, String kind) => EnrichFeedback(
    surface: row.surface,
    entity: row.entity,
    accepted: false,
    signal: kind,
    note: row.note,
    at: at,
    context: row.context,
    proposedBy: row.proposedBy,
    origin: row.origin,
  );
  final reported = {
    for (final row in all)
      if (row.signal == enrichIgnored) _offer(row),
  };
  final answered = <String>{for (final row in decisions) _offer(row)};
  DateTime? lastAnswer;
  for (final row in decisions) {
    if (row.proposedBy == 'auto') continue;
    final time = DateTime.tryParse(row.at);
    if (time != null && (lastAnswer == null || time.isAfter(lastAnswer))) {
      lastAnswer = time;
    }
  }

  final result = <EnrichFeedback>[];
  for (final row in shown) {
    final time = DateTime.tryParse(row.at);
    if (!row.onScreen ||
        time == null ||
        now.difference(time) < enrichIgnoredAfter ||
        lastAnswer == null ||
        !lastAnswer.isAfter(time) ||
        answered.contains(_offer(row)) ||
        !reported.add(_offer(row))) {
      continue;
    }
    final text = await source(row.note);
    if (text != null && _stillOpen(row, text)) {
      result.add(signal(row, enrichIgnored));
    }
  }

  // The latest word on each link, from any device.
  final latest = <(String, String), EnrichFeedback>{};
  // A forgotten accept says nothing any more, so its missing link doesn't.
  for (final row in await loadEnrichLessons(storage)) {
    if (row.signal == enrichIgnored) continue;
    final key = (row.note, row.entity);
    final seen = latest[key];
    if (seen == null || row.at.compareTo(seen.at) >= 0) latest[key] = row;
  }
  final ids = {for (final note in index.notesByPath.values) note.id};
  final checked = <(String, String)>{};
  for (final row in all.reversed) {
    final time = DateTime.tryParse(row.at);
    if (!row.accepted ||
        !row.linked ||
        time == null ||
        now.difference(time) < enrichRemovedAfter ||
        !ids.contains(row.entity) ||
        latest[(row.note, row.entity)]?.at != row.at ||
        !checked.add((row.note, row.entity))) {
      continue;
    }
    final text = await source(row.note);
    if (text != null &&
        !_links(text, row.entity) &&
        _plainIn(text, row.surface)) {
      result.add(signal(row, enrichRemoved));
    }
  }
  return result;
}

Future<List<EnrichFeedback>> _own(VaultStorage storage, String path) async {
  if (!await storage.exists(path)) return const [];
  return EnrichFeedback.parseLedger(await storage.readText(path));
}

/// The offer as the user saw it: the note, the words and the sort of answer.
/// Not the page, which the user can change before accepting.
String _offer(EnrichFeedback row) {
  final entity = row.entity;
  final kind = entity == enrichLoanEntity || entity.startsWith('proposed:')
      ? entity
      : RegExp('^(tag|marker):').hasMatch(entity)
      ? entity
      : 'link';
  return '${row.note}\n$kind\n${enrichKey(row.surface)}';
}

bool _stillOpen(EnrichFeedback row, String text) {
  final entity = row.entity;
  if (entity.startsWith('tag:')) {
    return !scanNote(row.note, text).tags.contains(entity.substring(4));
  }
  if (entity.startsWith('marker:')) {
    return text
        .split('\n')
        .any(
          (line) =>
              enrichPlainLine(line) == row.surface &&
              !_links(line, entity.substring(7)),
        );
  }
  if (entity == enrichLoanEntity || entity.startsWith('proposed:')) return true;
  return !(entity.isNotEmpty && _links(text, entity)) &&
      _plainIn(text, row.surface);
}

bool _links(String text, String id) => helperNames.any(
  (name) => text.contains('#$name.ref-note(${typstString(id)}'),
);

bool _plainIn(String text, String surface) =>
    text.split('\n').any((line) => enrichIsPlain(line, surface));
