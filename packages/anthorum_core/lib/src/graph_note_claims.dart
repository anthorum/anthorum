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
  var c = a.s.compareTo(b.s);
  if (c == 0) c = a.r.compareTo(b.r);
  if (c == 0) c = a.o.compareTo(b.o);
  if (c == 0) c = a.src.id.compareTo(b.src.id);
  return c;
}

/// Links, accepted mentions, entity slots, citations and repositories of
/// every note in [index]; [feedback] is the mention ledger
/// ([loadEnrichFeedback]). [relations], when given, keeps only those
/// relations (the graph reads `links_to`, `cites` and `about`).
List<Claim> noteClaims(
  VaultIndex index, {
  Ontology? ontology,
  List<EnrichFeedback> feedback = const [],
  Set<String>? relations,
}) {
  bool keeps(String relation) => relations?.contains(relation) ?? true;
  final resolver = LinkResolver(index.notes);
  final o = ontology ?? Ontology(const [kCoreOntology]);
  final claims = <String, Claim>{};
  final entitySlot = <String, bool>{}; // slotFor per note is most of the time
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
    // The fields [Claim.key] hashes; a sha256 per claim costs more here.
    claims.putIfAbsent('$id\u0000$relation\u0000$object', () => claim);
  }

  for (final note in index.notes) {
    final at = _at(note);
    for (final target in keeps('links_to') ? note.outgoingLinks : const []) {
      if (!target.contains('://')) {
        add(note, 'links_to', target, resolve: true, at: at);
      }
    }
    void slot(String key, Object? value) {
      if (keeps(key) &&
          entitySlot.putIfAbsent(
            '${note.kind}\u0000$key',
            () => o.slotFor(note.kind, key)?['type'] == 'entity',
          )) {
        for (final target in Ontology.slotValues(value, entity: true)) {
          add(note, key, target, resolve: true, at: at);
        }
      }
    }

    // The order of `{...properties, 'part_of': partOf}`, without the copy.
    for (final entry in note.properties.entries) {
      slot(entry.key, entry.key == 'part_of' ? note.partOf : entry.value);
    }
    if (!note.properties.containsKey('part_of')) slot('part_of', note.partOf);
    for (final key in keeps('cites') ? note.citations : const <String>[]) {
      add(note, 'cites', 'cite:$key', at: at);
    }
    final repo = repoOfProperties(note.properties);
    if (repo != null && keeps('about')) add(note, 'about', repo.slug, at: at);
  }
  final last = <(String, String), EnrichFeedback>{};
  for (final row in feedback) {
    last[(row.note, row.entity)] = row;
  }
  for (final row
      in keeps('mentions') ? last.values : const <EnrichFeedback>[]) {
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
