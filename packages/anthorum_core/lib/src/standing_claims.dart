// Every claim of the vault graph, without those whose source the person
// corrected (SL.9).

import 'enrich.dart' show loadEnrichFeedback;
import 'graph_claims.dart';
import 'graph_note_claims.dart';
import 'models.dart';
import 'ontology.dart';
import 'passages.dart';
import 'storage.dart';

/// [claims] without those a model or an agent read from words that their note
/// no longer has (SL.9): the person corrected or deleted them. A claim on code
/// stays; its source is not in the vault.
Future<List<Claim>> standingClaims(
  VaultStorage storage,
  Iterable<Claim> claims,
) async {
  final all = claims.toList();
  final notes = await readNotesById(storage, {
    for (final claim in all) ?quotedNote(claim),
  });
  final words = {
    for (final MapEntry(:key, :value) in notes.entries)
      key: [for (final note in value) normalPassage(note.source)],
  };
  return [
    for (final claim in all)
      if (quotedNote(claim) case final id?
          when !(words[id] ?? const []).any(
            (text) => text.contains(normalPassage(claim.src.quote!)),
          ))
        ...const []
      else
        claim,
  ];
}

/// The note whose words a model or an agent quotes for [claim], else null.
String? quotedNote(Claim claim) =>
    claim.by == 'human' ||
        claim.by.startsWith('parser:') ||
        (claim.src.quote ?? '').trim().isEmpty ||
        claim.src.id.contains(':')
    ? null
    : claim.src.id.split('#').first;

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
    ...await standingClaims(
      storage,
      (await readVaultClaims(storage)).map((e) => e.claim),
    ),
  ]) {
    final old = claims[claim.key];
    if (old == null || rank(claim) < rank(old)) claims[claim.key] = claim;
  }
  return claims.values.toList()..sort(compareClaims);
}
