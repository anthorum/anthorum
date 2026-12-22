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

/// One claim of a note with the note path its object resolved to (null
/// when the object is not a note of the index).
typedef NoteClaim = ({Claim claim, String? target});

/// Keeps each note's claims between index builds (graph format GF.3c): a
/// note whose bytes did not change keeps its claims as long as no note was
/// added, removed or renamed (ids, titles, aliases and paths decide how a
/// link resolves). The indexer holds one per vault.
class NoteClaimsCache {
  Object? _signature;
  final _notes = <String, (Object, List<NoteClaim>)>{};

  /// Notes whose claims the last [claimsByNote] call reused or computed.
  int reused = 0, computed = 0;
}

/// What makes a note's claims the same as last time: its bytes, how they
/// were read, and its file stamp (`at` is its modified day).
Object? _noteKey(NoteRef note) => note.fingerprint == null
    ? null
    : (
        note.fingerprint,
        note.contentHash,
        note.metadataSource,
        note.modifiedMillis,
      );

/// The claims of each note of [index] (path to claims, in [index.notes]
/// order), without accepted mentions. [cache] reuses the claims of notes
/// that did not change; [resolver] must be built from the same notes.
Map<String, List<NoteClaim>> claimsByNote(
  VaultIndex index, {
  Ontology? ontology,
  Set<String>? relations,
  NoteClaimsCache? cache,
  LinkResolver? resolver,
}) {
  final o = ontology ?? Ontology(const [kCoreOntology]);
  if (cache != null) {
    var names = 0;
    for (final note in index.notes) {
      names ^= Object.hash(
        note.id,
        note.title,
        note.path,
        note.aliases.isEmpty ? 0 : Object.hashAll(note.aliases),
      );
    }
    final signature = (
      names,
      index.notes.length,
      index.version,
      ontology == null ? null : identityHashCode(ontology),
      relations == null ? null : (relations.toList()..sort()).join(','),
    );
    if (signature != cache._signature) {
      cache._notes.clear();
      cache._signature = signature;
    }
    cache.reused = cache.computed = 0;
  }
  LinkResolver? built = resolver;
  final entitySlot = <String, bool>{}; // slotFor per note is most of the time
  final result = <String, List<NoteClaim>>{};
  for (final note in index.notes) {
    final key = cache == null ? null : _noteKey(note);
    final kept = key == null ? null : cache!._notes[note.path];
    if (kept != null && kept.$1 == key) {
      result[note.path] = kept.$2;
      cache!.reused++;
      continue;
    }
    final claims = _claimsOfNote(
      note,
      index,
      built ??= LinkResolver(index.notes),
      o,
      entitySlot,
      relations,
    );
    result[note.path] = claims;
    if (cache != null) {
      cache.computed++;
      if (key != null) cache._notes[note.path] = (key, claims);
    }
  }
  if (cache != null) cache._notes.removeWhere((p, _) => !result.containsKey(p));
  return result;
}

NoteClaim _claim(
  VaultIndex index,
  LinkResolver resolver,
  NoteRef note,
  String relation,
  String target, {
  bool resolve = false,
  required String at,
}) {
  var object = target, sure = 'extracted';
  String? why, path;
  List<String>? maybe;
  if (resolve) {
    final result = resolver.resolve(target);
    switch (result.status) {
      case LinkResolutionStatus.resolved:
        path = result.path;
        object = _id(index.notesByPath[path]!);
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
  return (
    claim: Claim(
      s: id,
      r: relation,
      o: object,
      src: ClaimSource(id: id),
      by: 'human',
      sure: sure,
      why: why,
      maybe: maybe,
      at: at,
    ),
    target: path,
  );
}

List<NoteClaim> _claimsOfNote(
  NoteRef note,
  VaultIndex index,
  LinkResolver resolver,
  Ontology o,
  Map<String, bool> entitySlot,
  Set<String>? relations,
) {
  bool keeps(String relation) => relations?.contains(relation) ?? true;
  final at = _at(note);
  final out = <NoteClaim>[];
  final seen = <String>{};
  void add(String relation, String target, {bool resolve = false}) {
    final c = _claim(
      index,
      resolver,
      note,
      relation,
      target,
      resolve: resolve,
      at: at,
    );
    // By path when resolved: two notes sharing an id are two targets.
    if (seen.add('${c.claim.r}\u0000${c.target ?? c.claim.o}')) out.add(c);
  }

  for (final target in keeps('links_to') ? note.outgoingLinks : const []) {
    if (!target.contains('://')) add('links_to', target, resolve: true);
  }
  void slot(String key, Object? value) {
    if (keeps(key) &&
        entitySlot.putIfAbsent(
          '${note.kind}\u0000$key',
          () => o.slotFor(note.kind, key)?['type'] == 'entity',
        )) {
      for (final target in Ontology.slotValues(value, entity: true)) {
        add(key, target, resolve: true);
      }
    }
  }

  // The order of `{...properties, 'part_of': partOf}`, without the copy.
  for (final entry in note.properties.entries) {
    slot(entry.key, entry.key == 'part_of' ? note.partOf : entry.value);
  }
  if (!note.properties.containsKey('part_of')) slot('part_of', note.partOf);
  for (final key in keeps('cites') ? note.citations : const <String>[]) {
    add('cites', 'cite:$key');
  }
  final repo = repoOfProperties(note.properties);
  if (repo != null && keeps('about')) add('about', repo.slug);
  return out;
}

/// The repository a task's `files` are in: the `github` property of its note,
/// else of its project's note. [resolver] is asked for only when needed.
GitHubRepoRef? repoOfTask(
  TaskRef task,
  VaultIndex index, [
  LinkResolver Function()? resolver,
]) {
  final note = index.notesByPath[task.notePath];
  if (note == null) return null;
  final own = repoOfProperties(note.properties);
  final project = task.project ?? note.project;
  if (own != null || project == null) return own;
  final path = (resolver?.call() ?? LinkResolver(index.notes))
      .resolve(project)
      .path;
  final found = index.notesByPath[path];
  return found == null ? null : repoOfProperties(found.properties);
}

/// Every task of [index] that names files of a repository.
Iterable<({TaskRef task, GitHubRepoRef repo, List<TaskFile> files})>
tasksNamingFiles(VaultIndex index) sync* {
  LinkResolver? resolver;
  for (final task in index.tasks) {
    final files = parseTaskFiles(task.properties['files']);
    if (files.isEmpty) continue;
    final repo = repoOfTask(
      task,
      index,
      () => resolver ??= LinkResolver(index.notes),
    );
    if (repo != null) yield (task: task, repo: repo, files: files);
  }
}

/// A `mentions` claim from a note to each file its tasks name (and to the
/// declaration, when one is given); the tasks' titles are the quote.
Iterable<Claim> _taskFileClaims(VaultIndex index) sync* {
  final named = <(String, String), (NoteRef, Set<String>)>{};
  for (final (:task, :repo, :files) in tasksNamingFiles(index)) {
    final note = index.notesByPath[task.notePath]!;
    for (final file in files) {
      final path = '${repo.slug}:${file.path}';
      for (final object in [
        path,
        if (file.decl != null) '$path#${file.decl}',
      ]) {
        (named[(_id(note), object)] ??= (note, {})).$2.add(task.text);
      }
    }
  }
  for (final MapEntry(key: (id, object), value: (note, titles))
      in named.entries) {
    yield Claim(
      s: id,
      r: 'mentions',
      o: object,
      src: ClaimSource(id: id, quote: titles.join('; ')),
      by: 'human',
      sure: 'extracted',
      at: _at(note),
    );
  }
}

/// Links, accepted mentions, task files, entity slots, citations and
/// repositories of every note in [index]; [feedback] is the mention ledger
/// ([loadEnrichFeedback]). [relations], when given, keeps only those
/// relations (the graph reads `links_to`, `cites` and `about`).
List<Claim> noteClaims(
  VaultIndex index, {
  Ontology? ontology,
  List<EnrichFeedback> feedback = const [],
  Set<String>? relations,
  NoteClaimsCache? cache,
}) {
  final claims = <String, Claim>{};
  void keep(Claim claim) =>
      // The fields [Claim.key] hashes; a sha256 per claim costs more here.
      claims.putIfAbsent(
        '${claim.s}\u0000${claim.r}\u0000${claim.o}',
        () => claim,
      );
  final byNote = claimsByNote(
    index,
    ontology: ontology,
    relations: relations,
    cache: cache,
  );
  for (final list in byNote.values) {
    for (final c in list) {
      keep(c.claim);
    }
  }
  if (relations?.contains('mentions') ?? true) {
    _taskFileClaims(index).forEach(keep);
    final last = <(String, String), EnrichFeedback>{};
    for (final row in feedback) {
      last[(row.note, row.entity)] = row;
    }
    LinkResolver? resolver;
    for (final row in last.values) {
      final note = index.notesByPath[row.note];
      if (note == null ||
          !row.accepted ||
          row.shown ||
          row.entity == enrichIgnoreEntity) {
        continue;
      }
      keep(
        _claim(
          index,
          resolver ??= LinkResolver(index.notes),
          note,
          'mentions',
          row.entity,
          resolve: true,
          at: _date.hasMatch(row.at) ? row.at.substring(0, 10) : _at(note),
        ).claim,
      );
    }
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
