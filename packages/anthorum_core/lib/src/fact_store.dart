// Fact records and human decisions read and written through [VaultStorage],
// so the app (any storage provider) and the CLI share one rule set
// (ADR 0009 Revision: only a human decision row accepts a fact).

import 'dart:convert';

import 'agent_facts.dart';
import 'passages.dart';
import 'scanner.dart';
import 'storage.dart';

/// Folder of the fact records.
const factRecordsFolder = 'notes/records/$factKind';

/// Every fact record in the vault, sorted by id.
Future<List<AgentFact>> readFactRecords(VaultStorage storage) async {
  if (!await storage.exists(factRecordsFolder)) return [];
  final facts = <AgentFact>[];
  for (final entry in await storage.list(path: factRecordsFolder)) {
    if (entry.isDirectory || !entry.path.endsWith('.typ')) continue;
    final path = entry.path.startsWith('$factRecordsFolder/')
        ? entry.path
        : '$factRecordsFolder/${entry.path.split('/').last}';
    final String source;
    try {
      source = await storage.readText(path);
    } on FormatException {
      continue; // Not text: one damaged record must not hide the others.
    }
    final note = scanNote(path, source);
    if (note.kind != factKind) continue;
    facts.add(
      AgentFact.fromRecord(
        id: note.id,
        path: path,
        title: note.title,
        properties: note.properties,
      ),
    );
  }
  facts.sort((a, b) => a.id.compareTo(b.id));
  return facts;
}

/// Human decisions on facts, oldest first. By their time, not by their place
/// in the file: rows that came from another vault or device stand at the end.
Future<List<FactDecision>> readFactDecisions(VaultStorage storage) async {
  if (!await storage.exists(factDecisionsPath)) return [];
  final rows = parseFactDecisions(await storage.readText(factDecisionsPath));
  final order = [for (var i = 0; i < rows.length; i++) i]
    ..sort((a, b) {
      final byTime = rows[a].at.compareTo(rows[b].at);
      return byTime != 0 ? byTime : a.compareTo(b);
    });
  return [for (final i in order) rows[i]];
}

/// Appends a human decision row on [fact]'s current content: the same row
/// `anthorum facts accept|retract|supersede` writes.
Future<void> recordFactDecision(
  VaultStorage storage,
  AgentFact fact,
  String decision, {
  DateTime? now,
}) async {
  if (!factDecisions.contains(decision)) {
    throw ArgumentError.value(decision, 'decision');
  }
  final row = FactDecision(
    fact.id,
    decision,
    fact.contentHash,
    (now ?? DateTime.now()).toUtc().toIso8601String(),
  );
  await storage.appendBytes(
    factDecisionsPath,
    utf8.encode('${jsonEncode(row.toJson())}\n'),
  );
}

/// The fingerprint of the passage of its note that [cite] rests on. A note of
/// one passage needs no words; else null, unless [mustName], when it throws a
/// [FormatException] that says how to name it.
Future<({String sha, String place})?> citedPassage(
  VaultStorage storage,
  FactCitation cite, {
  bool mustName = false,
}) async {
  final notes = (await readNotesById(storage, {cite.note!}))[cite.note];
  if (notes == null) throw FormatException('No note with id ${cite.note}.');
  ({String sha, String place}) found(String source, String passage) {
    final sha = passageSha(passage);
    return (sha: sha, place: passagePlace(source, sha)!);
  }

  if (cite.words case final words?) {
    for (final note in notes) {
      final passage = passageWith(note.source, words);
      if (passage != null) return found(note.source, passage);
    }
    throw FormatException(
      'The words "$words" are not in exactly one paragraph of note '
      '${cite.note}. Copy them from get_note, and take more of them.',
    );
  }
  final passages = {for (final n in notes) ...notePassages(n.source)};
  if (passages.length == 1) return found(notes.first.source, passages.single);
  if (!mustName) return null;
  throw FormatException(
    'Say which paragraph of the note this rests on: '
    'note:${cite.note} "some exact words of it".',
  );
}

/// Proposals that may wait at once; more are refused (flood guard).
const maxWaitingProposals = 20;

String _normal(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(RegExp(r'[.!;,\s]+$'), '')
    .trim();

/// The guards on an agent's proposal (MCP `remember`, `anthorum facts
/// propose`): a source, at least one citation that resolves now, no
/// duplicate of any fact, and fewer than [maxWaitingProposals] waiting.
/// Throws a [FormatException] the agent can act on.
Future<void> checkFactProposal(
  VaultStorage storage, {
  required String statement,
  required List<String> cites,
  required String source,
}) async {
  if (source.trim().isEmpty) {
    throw const FormatException('A proposal needs a source.');
  }
  if (cites.isEmpty) {
    throw const FormatException('A proposal needs at least one citation.');
  }
  final facts = await readFactRecords(storage);
  final decisions = await readFactDecisions(storage);
  final waiting = facts
      .where((f) => factStatus(f, decisions) == 'proposed')
      .length;
  // shortcut: no lock across server processes, so racing ones can pass
  // the count together; add one if agents ever run many servers at once.
  if (waiting >= maxWaitingProposals) {
    throw FormatException(
      '$waiting proposals are waiting for the user. Ask the user to review '
      'them in Incoming (or anthorum facts --status proposed) before '
      'proposing more.',
    );
  }
  // Every citation must name something that exists now.
  final parsed = <FactCitation>[];
  for (final text in cites) {
    final cite = FactCitation.parse(text);
    if (cite == null) {
      throw FormatException(
        'Cannot read citation "$text". Use owner/name:path, '
        'owner/name:path#declaration or note:<id>.',
      );
    }
    parsed.add(cite);
  }
  final maps = await loadRepoMaps(storage);
  for (final cite in parsed) {
    if (cite.isNote) {
      await citedPassage(storage, cite, mustName: true);
    } else {
      final map = maps[cite.repo!.toLowerCase()];
      if (map == null) {
        throw FormatException(
          'No repo map for ${cite.repo}: the user maps it in Anthorum '
          '(Repo map) before decisions can cite it.',
        );
      }
      if (checkCodeCitation(cite, map) == FactCheck.missing) {
        throw FormatException('$cite is not in the repo map of ${cite.repo}.');
      }
    }
  }
  String key(String statement, Iterable<String> cites) => jsonEncode([
    _normal(statement),
    [
      // The pinned commit does not make a citation different.
      for (final c in cites)
        _normal(c.replaceFirst(RegExp(r'@[0-9a-fA-F]{7,40}:'), ':')),
    ]..sort(),
  ]);
  final mine = key(statement, parsed.map((c) => '$c'));
  final same = facts.where((f) => key(f.statement, f.citeTexts) == mine);
  if (same.isNotEmpty) {
    throw FormatException(
      'The same decision already exists: ${same.first.id} '
      '(${factStatus(same.first, decisions)}).',
    );
  }
}

/// In an exported copy only: the day it was made (`YYYY-MM-DD`).
const factsCopyDatePath = '_system/decisions/facts-copied.txt';

/// Copies the decisions that are memory on [today] (`YYYY-MM-DD`) from the
/// vault [from] to the folder [to], so sessions without the vault can recall
/// them: the records byte for byte (a decision hashes their text) and their
/// decision rows. Only facts that concern [repo] (lower-case `owner/name`),
/// never one tagged `private` or resting on a passage the person changed
/// since. What was exported before and is no longer
/// memory leaves [to]; proposals waiting there stay. Returns the ids now in
/// the copy, and the ids held back as private.
Future<({List<String> copied, List<String> private})> exportFacts(
  VaultStorage from,
  VaultStorage to, {
  required String repo,
  required String today,
}) async {
  final decisions = await readFactDecisions(from);
  final copied = <String>[], private = <String>[];
  final decided = {for (final d in decisions) d.fact};
  for (final d in await readFactDecisions(to)) {
    decided.add(d.fact);
  }
  await to.createDirectory(factRecordsFolder);
  final facts = await readFactRecords(from);
  final passages = await readPassageShas(from, citedNotes(facts));
  for (final fact in facts) {
    if (!fact.concerns(repo) ||
        !factIsMemoryOn(fact, decisions, today) ||
        verifyFact(fact, maps: const {}, passages: passages).held) {
      continue;
    }
    final text = await from.readText(fact.path);
    if (scanNote(fact.path, text).tags.contains('private')) {
      private.add(fact.id);
      continue;
    }
    await to.writeText(fact.path, text);
    copied.add(fact.id);
  }
  for (final old in await readFactRecords(to)) {
    if (decided.contains(old.id) && !copied.contains(old.id)) {
      await to.delete(old.path);
    }
  }
  await to.createDirectory('_system/decisions');
  await to.writeText(factsCopyDatePath, today);
  await to.writeText(
    factDecisionsPath,
    [
      for (final d in decisions)
        if (copied.contains(d.fact)) '${jsonEncode(d.toJson())}\n',
    ].join(),
  );
  return (copied: copied, private: private);
}

/// Brings the undecided proposals of the folder [from] into the vault [to],
/// where they wait in Incoming; [from] keeps them until an export after the
/// user decided. Skips what the vault has (same id or statement) and stops at
/// [maxWaitingProposals]. Returns the ids brought in and how many found no room.
Future<({List<String> added, int noRoom})> importFactProposals(
  VaultStorage from,
  VaultStorage to,
) async {
  final known = await readFactRecords(to);
  final decisions = await readFactDecisions(to);
  final ids = {for (final f in known) f.id};
  final statements = {for (final f in known) _normal(f.statement)};
  var waiting = known
      .where((f) => factStatus(f, decisions) == 'proposed')
      .length;
  final theirs = await readFactDecisions(from);
  final added = <String>[];
  var noRoom = 0;
  for (final fact in await readFactRecords(from)) {
    if (factStatus(fact, theirs) != 'proposed' ||
        fact.path != '$factRecordsFolder/${fact.id}.typ' ||
        ids.contains(fact.id) ||
        !statements.add(_normal(fact.statement))) {
      continue;
    }
    if (waiting >= maxWaitingProposals) {
      noRoom++;
      continue;
    }
    await to.createDirectory(factRecordsFolder);
    await to.writeText(fact.path, await from.readText(fact.path));
    added.add(fact.id);
    waiting++;
  }
  return (added: added, noRoom: noRoom);
}
