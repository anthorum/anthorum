// The claims a note holds (docs/graph-format.md, "Claims a note holds"):
// computed from the vault index on every call, never written.

import 'enrich.dart';
import 'graph_claims.dart';
import 'models.dart';
import 'ontology.dart';
import 'repo_map.dart';
import 'scanner.dart';
import 'storage.dart';

String _id(NoteRef note) => note.id.isEmpty ? note.path : note.id;
final _date = RegExp(r'^\d{4}-\d{2}-\d{2}');
String _at(NoteRef note) => _date.hasMatch(note.date ?? '')
    ? note.date!.substring(0, 10)
    : note.modifiedMillis == null
    ? 'unknown'
    : DateTime.fromMillisecondsSinceEpoch(
        note.modifiedMillis!,
        isUtc: true,
      ).toIso8601String().substring(0, 10);

int _compare(Claim a, Claim b) {
  for (final pair in [
    (a.s, b.s),
    (a.r, b.r),
    (a.o, b.o),
    (a.src.id, b.src.id),
  ]) {
    final c = pair.$1.compareTo(pair.$2);
    if (c != 0) return c;
  }
  return 0;
}

/// Links, accepted mentions, entity slots, citations and repositories of
/// every note in [index]; [feedback] is the mention ledger
/// ([loadEnrichFeedback]).
List<Claim> noteClaims(
  VaultIndex index, {
  Ontology? ontology,
  List<EnrichFeedback> feedback = const [],
}) {
  final resolver = LinkResolver(index.notes);
  final o = ontology ?? Ontology(const [kCoreOntology]);
  final claims = <String, Claim>{};
  void add(
    NoteRef note,
    String relation,
    String target, {
    bool resolve = false,
    String? at,
  }) {
    var object = target, sure = 'extracted';
    String? why;
    List<String>? maybe;
    if (resolve) {
      final result = resolver.resolve(target);
      switch (result.status) {
        case LinkResolutionStatus.resolved:
          object = _id(index.notesByPath[result.path]!);
        case LinkResolutionStatus.ambiguous:
          object = '?$target';
          sure = 'ambiguous';
          why = 'several notes match';
          maybe =
              result.candidates.map((p) => _id(index.notesByPath[p]!)).toList()
                ..sort();
        case LinkResolutionStatus.unresolved:
          object = '?$target';
          sure = 'inferred';
          why = 'target not found';
      }
    }
    final id = _id(note);
    final claim = Claim(
      s: id,
      r: relation,
      o: object,
      src: ClaimSource(id: id),
      by: 'human',
      sure: sure,
      why: why,
      maybe: maybe,
      at: at ?? _at(note),
    );
    claims.putIfAbsent(claim.key, () => claim);
  }

  for (final note in index.notes) {
    for (final target in note.outgoingLinks) {
      if (!target.contains('://')) add(note, 'links_to', target, resolve: true);
    }
    for (final entry in {...note.properties, 'part_of': note.partOf}.entries) {
      if (o.slotFor(note.kind, entry.key)?['type'] == 'entity') {
        for (final target in Ontology.slotValues(entry.value, entity: true)) {
          add(note, entry.key, target, resolve: true);
        }
      }
    }
    for (final key in note.citations) {
      add(note, 'cites', 'cite:$key');
    }
    final repo = repoOfProperties(note.properties);
    if (repo != null) add(note, 'about', repo.slug);
  }
  final last = <(String, String), EnrichFeedback>{};
  for (final row in feedback) {
    last[(row.note, row.entity)] = row;
  }
  for (final row in last.values) {
    final note = index.notesByPath[row.note];
    if (note == null ||
        !row.accepted ||
        row.shown ||
        row.entity == enrichIgnoreEntity) {
      continue;
    }
    add(
      note,
      'mentions',
      row.entity,
      resolve: true,
      at: _date.hasMatch(row.at) ? row.at.substring(0, 10) : _at(note),
    );
  }
  return claims.values.toList()..sort(_compare);
}

/// Precedence when two claims share a key: human over parser over model (agent counts as model).
Future<List<Claim>> allClaims(VaultStorage storage, VaultIndex index) async {
  final notes = noteClaims(
    index,
    ontology: (await loadOntology(storage)).ontology,
    feedback: await loadEnrichFeedback(storage),
  );
  final claims = <String, Claim>{};
  int rank(Claim c) => c.by == 'human'
      ? 0
      : c.by.startsWith('parser:')
      ? 1
      : 2;
  for (final claim in [
    ...notes,
    ...(await readVaultClaims(storage)).map((e) => e.claim),
  ]) {
    final old = claims[claim.key];
    if (old == null || rank(claim) < rank(old)) claims[claim.key] = claim;
  }
  return claims.values.toList()..sort(_compare);
}
