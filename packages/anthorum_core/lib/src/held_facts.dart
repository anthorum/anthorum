// Decisions that wait for the person: new ones, and those a correction holds
// back until the person says that they still hold (SL.9).

import 'agent_facts.dart';
import 'corrections.dart';
import 'fact_store.dart';
import 'models.dart' show VaultIndex;
import 'passages.dart';
import 'scanner.dart' show replaceNoteProperty;
import 'storage.dart';
import 'write_turns.dart';

/// A decision that waits for the person. [status] is `proposed`, `edited`, or
/// `held` when a passage it rests on changed or is gone. [now] is then what
/// stands there, per citation, or null where nothing does: such a decision
/// can only be dropped. [rests] is, for one that is not held, the paragraph of
/// a note that it rests on, per citation.
typedef WaitingFact = ({
  AgentFact fact,
  String status,
  Map<String, ({String path, String text})?> now,
  Map<String, ({String path, String text})> rests,
});

/// Every decision that waits for the person: new ones, edited ones, and those
/// that a correction holds back (SL.9). A cited note that isn't here and has
/// no deletion receipt may still arrive by sync, so it doesn't ask yet.
/// [scanned] as in [readNotesById].
Future<List<WaitingFact>> waitingFacts(
  VaultStorage storage, {
  VaultIndex? scanned,
}) async {
  final facts = await readFactRecords(storage);
  final decisions = await readFactDecisions(storage);
  final today = DateTime.now().toIso8601String().substring(0, 10);
  final asked = [
    for (final fact in facts)
      if (factStatus(fact, decisions) case final status
          when status == 'proposed' ||
              status == 'edited' ||
              factIsMemoryOn(fact, decisions, today))
        (fact: fact, status: status),
  ];
  final cited = citedNotes(asked.map((a) => a.fact));
  final notes = await readNotesById(storage, cited, scanned: scanned);
  final deleted = cited.every(notes.containsKey)
      ? const <String>{}
      : (await readDeletionReceipts(storage)).keys.toSet();
  final passages = {
    for (final id in cited)
      if (notes[id] case final found?)
        id: {for (final note in found) ...passageShas(note.source)},
  };
  final out = <WaitingFact>[];
  for (final (:fact, :status) in asked) {
    final verdict = verifyFact(fact, maps: const {}, passages: passages);
    final now = <String, ({String path, String text})?>{};
    for (final id in verdict.heldBy) {
      final cite = 'note:$id';
      final found = notes[id];
      if (found == null) {
        if (deleted.contains(id)) now[cite] = null;
        continue;
      }
      final text = passageAt(
        found.first.source,
        fact.places[cite],
        about: '${fact.statement} ${fact.reason ?? ''}',
      );
      now[cite] = text == null ? null : (path: found.first.path, text: text);
    }
    if (now.isNotEmpty) {
      out.add((fact: fact, status: 'held', now: now, rests: const {}));
    } else if (status != 'accepted') {
      final rests = <String, ({String path, String text})>{};
      for (final MapEntry(key: cite, value: sha) in fact.shas.entries) {
        final id = FactCitation.parse(cite)?.note;
        for (final note in notes[id] ?? const []) {
          for (final text in notePassages(note.source)) {
            if (passageSha(text) == sha) {
              rests[cite] ??= (path: note.path, text: text);
            }
          }
        }
      }
      out.add((fact: fact, status: status, now: now, rests: rests));
    }
  }
  return out;
}

/// Ids of [facts] that agents don't get, though they were accepted: the text
/// they cite changed or is gone (SL.9).
Future<Set<String>> heldFactIds(
  VaultStorage storage,
  Iterable<AgentFact> facts,
) async {
  final passages = await readPassageShas(storage, citedNotes(facts));
  return {
    for (final fact in facts)
      if (verifyFact(fact, maps: const {}, passages: passages).held) fact.id,
  };
}

/// The record of [fact] as its file is now.
Future<AgentFact?> _recordOf(VaultStorage storage, AgentFact fact) async =>
    (await readFactRecords(
      storage,
    )).where((f) => f.path == fact.path).firstOrNull;

/// The person says that a decision holds. One held back is tied to what its
/// note says now ("Still holds"); false when nothing stands there any more.
Future<bool> acceptWaitingFact(VaultStorage storage, WaitingFact item) async {
  var fact = item.fact;
  if (item.now.isNotEmpty) {
    if (item.now.values.contains(null)) return false;
    final shas = {...fact.shas}, places = {...fact.places};
    for (final MapEntry(key: cite, value: passage) in item.now.entries) {
      shas[cite] = passageSha(passage!.text);
      // The note is gone or changed again since the person looked.
      if (!await storage.exists(passage.path)) return false;
      final place = passagePlace(
        await storage.readText(passage.path),
        shas[cite]!,
      );
      if (place == null) return false;
      places[cite] = place;
    }
    final written = await inWriteTurn(storage, item.fact.path, () async {
      // The decision was written again since the person looked.
      if ((await _recordOf(storage, item.fact))?.contentHash !=
          item.fact.contentHash) {
        return false;
      }
      var text = await storage.readText(item.fact.path);
      for (final (key, values) in [
        ('cite_shas', shas),
        ('cite_places', places),
      ]) {
        text = replaceNoteProperty(text, key, [
          for (final cite in item.fact.citeTexts) values[cite] ?? '',
        ]);
      }
      await storage.writeText(item.fact.path, text);
      return true;
    });
    if (!written) return false;
    final saved = await _recordOf(storage, item.fact);
    if (saved == null) return false;
    fact = saved;
  }
  await recordFactDecision(storage, fact, 'accepted');
  return true;
}

/// Notes in this device's log which corrections of others have arrived: notes
/// deleted elsewhere, and decisions a changed paragraph holds back.
/// [scanned] as in [readNotesById].
Future<void> recordArrived(
  VaultStorage storage, {
  required String device,
  VaultIndex? scanned,
}) async {
  final receipts = await readDeletionReceipts(storage);
  final here = await readNotesById(
    storage,
    receipts.keys.toSet(),
    scanned: scanned,
  );
  await recordSeen(storage, [
    for (final receipt in receipts.values)
      if (receipt.path.isNotEmpty &&
          receipt.device != device &&
          !here.containsKey(receipt.note))
        'deleted:${receipt.note}@${receipt.at}',
    for (final item in await waitingFacts(storage, scanned: scanned))
      for (final MapEntry(:key, :value) in item.now.entries)
        if (value != null)
          'held:${item.fact.id}@$key@${passageSha(value.text)}',
  ], device: device);
}

/// The answer of `anthorum corrections check` and MCP `corrections`.
Future<String> correctionsReport(
  VaultStorage storage, {
  List<Leftover>? leftovers,
  Iterable<String> notRead = const [],
}) async {
  final unread = <String>[...notRead];
  final left =
      leftovers ?? await correctionLeftovers(storage, onUnread: unread.add);
  final held = [
    for (final item in await waitingFacts(storage))
      if (item.now.isNotEmpty) item,
  ];
  final use = left.where((item) => item.kind == 'use').toList();
  final history = left.where((item) => item.kind == 'history').length;
  return [
    if (held.isEmpty)
      'No decision is held back.'
    else
      heldBackLine(held.length),
    for (final item in held)
      '- ${item.fact.id}: ${[for (final MapEntry(:key, :value) in item.now.entries) '$key ${value == null ? 'is gone, or its paragraph is' : 'changed'}'].join(', ')}',
    if (use.isEmpty)
      'Nothing in use names a deleted note or holds its text.'
    else
      'Still in use after a deletion: ${use.length}',
    for (final item in use) '- ${item.path} (${item.what} of ${item.note})',
    if (unread.isNotEmpty)
      'Could not be read, so not checked: ${unread.join(', ')}',
    if (history > 0)
      'Kept as history, which no agent tool reads: $history '
          '(earlier versions and logs)',
  ].join('\n');
}
