// Fact records and human decisions read and written through [VaultStorage],
// so the app (any storage provider) and the CLI share one rule set
// (ADR 0009 Revision: only a human decision row accepts a fact).

import 'dart:convert';

import 'agent_facts.dart';
import 'maintenance.dart';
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
    final note = scanNote(path, await storage.readText(path));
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

/// Human decisions on facts, oldest first.
Future<List<FactDecision>> readFactDecisions(VaultStorage storage) async =>
    await storage.exists(factDecisionsPath)
    ? parseFactDecisions(await storage.readText(factDecisionsPath))
    : [];

/// Facts waiting for a human: never decided (`proposed`) or changed since
/// the last decision (`edited`), with their status.
List<({AgentFact fact, String status})> factsAwaitingDecision(
  List<AgentFact> facts,
  List<FactDecision> decisions,
) => [
  for (final fact in facts)
    if (factStatus(fact, decisions) case final status
        when status == 'proposed' || status == 'edited')
      (fact: fact, status: status),
];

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

/// Whether a note with [id] exists: the saved index first, else a scan of
/// the note folders (an index can be stale or missing).
Future<bool> noteIdExists(VaultStorage storage, String id) async {
  final index = await loadVaultIndex(storage);
  if (index?.notes.any((n) => n.id == id) ?? false) return true;
  for (final e in await storage.list(recursive: true)) {
    if (e.isDirectory ||
        !e.path.endsWith('.typ') ||
        e.path.startsWith('_system/') ||
        e.path.startsWith('_index/')) {
      continue;
    }
    if (scanNote(e.path, await storage.readText(e.path)).id == id) return true;
  }
  return false;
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
      if (!await noteIdExists(storage, cite.note!)) {
        throw FormatException('No note with id ${cite.note}.');
      }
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
  final mine = key(statement, cites);
  final same = facts.where((f) => key(f.statement, f.citeTexts) == mine);
  if (same.isNotEmpty) {
    throw FormatException(
      'The same decision already exists: ${same.first.id} '
      '(${factStatus(same.first, decisions)}).',
    );
  }
}
