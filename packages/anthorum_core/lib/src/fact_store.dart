// Fact records and human decisions read and written through [VaultStorage],
// so the app (any storage provider) and the CLI share one rule set
// (ADR 0009 Revision: only a human decision row accepts a fact).

import 'dart:convert';

import 'agent_facts.dart';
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
