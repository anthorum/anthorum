// Decision records of the agent memory (ADR 0009), written by the command line
// and the agent server.

import 'dart:io';

import '../anthorum_core.dart';
import 'record_write.dart';

/// Writes a new fact record (ADR 0009) and returns its id, or throws a
/// [FormatException] with a reason a person can act on. Code citations are
/// pinned to the saved map's commit and the cited file's content hash, note
/// citations to the fingerprint of their passage; a citation that the map or
/// the vault does not know is refused.
Future<String> writeFactRecord(
  Directory root, {
  required String statement,
  String? reason,
  String? said,
  List<String> cites = const [],
  String? source,
  required String agent,
  String? validFrom,
  String? validUntil,
}) async {
  final controls = RegExp(r'[\x00-\x1f\x7f-\x9f]');
  _checkDates(validFrom, validUntil);
  bool line(String? v, {int max = 2000}) =>
      v != null &&
      v.trim().isNotEmpty &&
      v.length <= max &&
      !controls.hasMatch(v);
  if (!line(statement, max: 500) ||
      !line(agent, max: 80) ||
      (reason != null && !line(reason)) ||
      (said != null && !line(said, max: 500)) ||
      (source != null && !line(source)) ||
      cites.length > 20 ||
      cites.any((c) => !line(c, max: 400))) {
    throw const FormatException('Invalid statement, reason, source or cite');
  }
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
  final maps = await loadRepoMaps(LocalVaultStorage(root), {
    for (final c in parsed)
      if (!c.isNote) c.repo!.toLowerCase(),
  });
  final pinned = <String>[], shas = <String>[], places = <String>[];
  for (final cite in parsed) {
    if (cite.isNote) {
      pinned.add('$cite');
      final passage = await citedPassage(LocalVaultStorage(root), cite);
      shas.add(passage?.sha ?? '');
      places.add(passage?.place ?? '');
      continue;
    }
    final map = maps[cite.repo!.toLowerCase()];
    final full = cite.pinned(map?.commit);
    if (map != null && checkCodeCitation(full, map) == FactCheck.missing) {
      throw FormatException(
        '$cite is not in the repo map of ${cite.repo}'
        '${map.commit == null ? '' : ' at ${map.commit}'}: '
        'check the path and declaration name.',
      );
    }
    pinned.add('$full');
    places.add('');
    shas.add(
      map?.files.where((f) => f.path == cite.path).firstOrNull?.sha ?? '',
    );
  }
  final now = DateTime.now().toUtc();
  final base = newFactId(statement, now);
  final title = statement.trim().length <= 120
      ? statement.trim()
      : '${statement.trim().substring(0, 119)}…';
  // The record file is made exclusively: who finds it taken (two writes in one
  // second with one slug) takes the next number.
  for (var n = 1; ; n++) {
    // With its number the id stays within the 80 characters a record allows.
    final number = n == 1 ? '' : '-$n';
    final room = 80 - number.length;
    final id = '${base.length <= room ? base : base.substring(0, room)}$number';
    try {
      await _write(
        root,
        create: true,
        VaultRecord(
          kind: factKind,
          id: id,
          title: title,
          owner: agent.trim(),
          properties: {
            'statement': statement.trim(),
            'reason': ?reason?.trim(),
            'said': ?said?.trim(),
            if (pinned.isNotEmpty) 'cites': pinned,
            if (shas.any((s) => s.isNotEmpty)) 'cite_shas': shas,
            if (places.any((p) => p.isNotEmpty)) 'cite_places': places,
            'source': ?source?.trim(),
            'agent': agent.trim(),
            'valid_from': ?validFrom,
            'valid_until': ?validUntil,
            'recorded_at': now.toIso8601String(),
          },
        ),
      );
      return id;
    } on PathExistsException {
      if (!await File('${root.path}/$factRecordsFolder/$id.typ').exists()) {
        throw const FormatException('Unable to write the record');
      }
    }
  }
}

void _checkDates(String? from, String? until) {
  for (final v in [?from, ?until]) {
    if (!isFactDay(v)) throw FormatException('Not a date (YYYY-MM-DD): $v');
  }
  if (from != null && until != null && from.compareTo(until) >= 0) {
    throw const FormatException('valid_from must be before valid_until');
  }
}

/// Writes a proposed fact (no decision row: status `proposed`) for the user
/// to accept or retract, or throws a [FormatException] the agent can act
/// on. Used by MCP `remember` and `anthorum facts propose`.
Future<String> proposeFact(
  Directory root, {
  required String statement,
  String? reason,
  String? said,
  required List<String> cites,
  required String source,
  required String agent,
  String? validFrom,
  String? validUntil,
}) async {
  await checkFactProposal(
    LocalVaultStorage(root),
    statement: statement,
    cites: cites,
    source: source,
  );
  return writeFactRecord(
    root,
    statement: statement,
    reason: reason,
    said: said,
    cites: cites,
    source: source,
    agent: agent,
    validFrom: validFrom,
    validUntil: validUntil,
  );
}

/// Adds [properties] to an existing fact record (its owner and title kept):
/// `replaces` on a new fact, `valid_until` on a superseded one.
Future<void> amendFactRecord(
  Directory root,
  AgentFact fact,
  Map<String, Object> properties,
) async {
  final note = scanNote(
    fact.path,
    await File('${root.path}/${fact.path}').readAsString(),
  );
  final owner = note.properties['owner'];
  await _write(
    root,
    VaultRecord(
      kind: factKind,
      id: fact.id,
      title: note.title,
      owner: owner is String ? owner : 'user',
      properties: properties,
    ),
  );
}

/// A decision record is written by the user's own command or is itself the
/// proposal, so it goes in directly, also where agents only propose.
Future<void> _write(
  Directory root,
  VaultRecord record, {
  bool create = false,
}) async {
  try {
    await writeRecord(
      root,
      record,
      NoteWrites(
        LocalVaultStorage(root),
        'facts',
        client: 'anthorum',
        propose: false,
      ),
      notes: NoteLookup(root),
      create: create,
    );
  } on PathExistsException {
    if (create) rethrow;
    throw const FormatException('Unable to write the record');
  } on FileSystemException catch (error) {
    throw FormatException('Unable to write the record: ${error.message}');
  }
}
