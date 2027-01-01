// Agent memory decisions (ADR 0009): small owned records of kind `fact` that
// say what was decided and why, cite the code or notes it is about, and count
// as memory only after a human decision row that hashes their exact text.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'repo_map.dart';
import 'storage.dart';
import 'values.dart' show slugify;

/// Record kind of a fact: `notes/records/fact/<id>.typ`.
const factKind = 'fact';

/// Human decisions on facts, one JSON row per decision, appended only by
/// `anthorum facts` (never by an MCP tool).
const factDecisionsPath = '_system/decisions/facts.jsonl';

/// Decisions a human can record on a fact.
const factDecisions = ['accepted', 'retracted', 'superseded'];

/// One citation: `owner/name[@commit]:path[#declaration]` for code, or
/// `note:<id>` for a vault note. A new citation of a note may name the passage
/// it rests on, `note:<id> "exact words"`; the record keeps only the
/// passage's fingerprint, so words the person deletes are not left here.
class FactCitation {
  const FactCitation.code({
    required String this.repo,
    required String this.path,
    this.decl,
    this.commit,
  }) : note = null,
       words = null;
  const FactCitation.note(String this.note, {this.words})
    : repo = null,
      path = null,
      decl = null,
      commit = null;

  final String? repo, path, decl, commit, note;

  /// Exact words of the cited passage, only in a citation being written.
  final String? words;

  static final _note = RegExp(r'^note:\s*(\S+)(?:\s+"(.+)")?$', dotAll: true);

  static final _code = RegExp(
    r'^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)(?:@([0-9a-fA-F]{7,40}))?:([^#\s][^#]*?)(?:#([^\s#]+))?$',
  );

  /// Parses a citation, or returns null when it has neither shape.
  static FactCitation? parse(String text) {
    final value = text.trim();
    if (value.startsWith('note:')) {
      final match = _note.firstMatch(value);
      return match == null
          ? null
          : FactCitation.note(match[1]!, words: match[2]);
    }
    final match = _code.firstMatch(value);
    if (match == null) return null;
    final path = match.group(3)!;
    if (path.startsWith('/') || path.split('/').contains('..')) return null;
    return FactCitation.code(
      repo: match.group(1)!,
      commit: match.group(2)?.toLowerCase(),
      path: path,
      decl: match.group(4),
    );
  }

  bool get isNote => note != null;

  /// The same citation pinned to [pin] when it has no commit yet.
  FactCitation pinned(String? pin) => isNote || commit != null || pin == null
      ? this
      : FactCitation.code(repo: repo!, path: path!, decl: decl, commit: pin);

  @override
  String toString() => isNote
      ? 'note:$note'
      : '$repo${commit == null ? '' : '@$commit'}:$path${decl == null ? '' : '#$decl'}';
}

/// Result of checking one citation, worst last.
///
/// `same` only says the cited source is byte-identical to when the fact was
/// written; `changed` says re-check the decision against the code, not that
/// it no longer holds. For a note it is about the cited passage: `unknown`
/// when the citation has no fingerprint of one (decided before SL.9).
enum FactCheck { same, unknown, changed, missing }

/// Checks a code citation against the repository's saved map (null when the
/// repository is not mapped). [sha] is the cited file's content hash when the
/// fact was written.
FactCheck checkCodeCitation(FactCitation cite, RepoMap? map, {String? sha}) {
  if (cite.isNote) throw ArgumentError('not a code citation');
  if (map == null) return FactCheck.unknown;
  final file = map.files.where((f) => f.path == cite.path).firstOrNull;
  if (file == null) return FactCheck.missing;
  if (cite.decl != null && !file.defs.any((d) => d.name == cite.decl)) {
    return FactCheck.missing;
  }
  if (sha != null && file.sha != null) {
    return sha == file.sha ? FactCheck.same : FactCheck.changed;
  }
  final pin = cite.commit, now = map.commit;
  return pin != null && now != null && now.startsWith(pin)
      ? FactCheck.same
      : FactCheck.changed;
}

/// A fact read from its record page.
class AgentFact {
  AgentFact({
    required this.id,
    required this.path,
    required this.statement,
    this.reason,
    this.said,
    this.source,
    this.agent,
    this.recordedAt,
    this.cites = const [],
    this.citeTexts = const [],
    this.badCites = const [],
    this.shas = const {},
    this.places = const {},
    this.validFrom,
    this.validUntil,
    this.replaces,
  });

  final String id, path, statement;
  final String? reason, source, agent;

  /// The person's own words that the decision was made from, when it comes
  /// from a conversation. Shown while it waits; not hashed, agents get the
  /// statement.
  final String? said;

  /// When the statement starts and stops being true in the world
  /// (`YYYY-MM-DD`, `valid_until` exclusive); null is open.
  final String? validFrom, validUntil;

  /// The fact this one supersedes (`anthorum facts supersede --by`).
  final String? replaces;
  final DateTime? recordedAt;
  final List<FactCitation> cites;

  /// Citation texts as written, in order (hashed with the statement).
  final List<String> citeTexts;

  /// Citation texts that did not parse; they count as missing.
  final List<String> badCites;

  /// Cited file content hash per citation text, when known.
  final Map<String, String> shas;

  /// Where a cited passage stood in its note, per citation text
  /// ([passagePlace]). Not hashed: it only helps to find the passage again.
  final Map<String, String> places;

  /// Reads a fact from a scanned record's id, path, title and properties.
  static AgentFact fromRecord({
    required String id,
    required String path,
    required String title,
    required Map<String, Object?> properties,
  }) {
    String? text(String key) {
      final value = properties[key];
      return value is String && value.trim().isNotEmpty ? value.trim() : null;
    }

    List<String> list(String key) {
      final raw = properties[key];
      return raw is String
          ? [raw]
          : raw is List
          ? [for (final v in raw) '$v']
          : const <String>[];
    }

    final texts = list('cites').where((t) => t.trim().isNotEmpty).toList();
    final cites = <FactCitation>[], bad = <String>[];
    for (final t in texts) {
      final cite = FactCitation.parse(t);
      cite == null ? bad.add(t) : cites.add(cite);
    }
    final hashes = list('cite_shas'), places = list('cite_places');
    return AgentFact(
      id: id,
      path: path,
      statement: text('statement') ?? title,
      reason: text('reason'),
      said: text('said'),
      source: text('source'),
      agent: text('agent') ?? text('owner'),
      recordedAt: DateTime.tryParse(text('recorded_at') ?? ''),
      cites: cites,
      validFrom: _day(text('valid_from')),
      validUntil: _day(text('valid_until')),
      replaces: text('replaces'),
      citeTexts: texts,
      badCites: bad,
      shas: {
        for (var i = 0; i < texts.length && i < hashes.length; i++)
          if (RegExp(r'^[0-9a-f]{16}$').hasMatch(hashes[i]))
            texts[i]: hashes[i],
      },
      places: {
        for (var i = 0; i < texts.length && i < places.length; i++)
          if (places[i].isNotEmpty) texts[i]: places[i],
      },
    );
  }

  /// sha256 over the statement, reason, citations and their hashes: what a
  /// human decision is about. Any edit makes earlier decisions not apply.
  String get contentHash => _hash(validUntil);

  /// [contentHash] as it was before `supersede --by` ended the fact: the
  /// same content with no `valid_until`.
  String get openHash => _hash(null);

  String _hash(String? until) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            statement,
            reason ?? '',
            citeTexts,
            [for (final t in citeTexts) shas[t] ?? ''],
            // Only when set, so facts without dates keep their hash.
            if (validFrom != null || until != null)
              [validFrom ?? '', until ?? ''],
          ]),
        ),
      )
      .toString();

  /// Whether the statement holds on [day] (`YYYY-MM-DD`).
  bool validOn(String day) =>
      (validFrom == null || validFrom!.compareTo(day) <= 0) &&
      (validUntil == null || day.compareTo(validUntil!) < 0);

  /// Repositories this fact cites.
  Set<String> get repos => {
    for (final c in cites)
      if (!c.isNote) c.repo!.toLowerCase(),
  };

  /// Whether this fact is about [repo] (lower-case `owner/name`): it cites
  /// that repository, or no repository at all (a decision that rests on
  /// notes only holds everywhere).
  ///
  /// A repository that moved is the same one under both names
  /// ([movedRepositories]): a decision made before the move still counts.
  bool concerns(String repo) {
    if (repos.isEmpty) return true;
    final name = sameRepository(repo);
    return repos.any((cited) => sameRepository(cited) == name);
  }

  /// How many content words of [query] ([plainWords]) appear in the
  /// statement, reason or citations (case ignored).
  int matchScore(String query) {
    final hay = [
      statement,
      reason ?? '',
      ...cites.map((c) => '$c'),
    ].join(' ').toLowerCase();
    return plainWords(query).where(hay.contains).length;
  }

  /// How many content words of [query] are whole words of the statement or
  /// reason; ranks facts with the same [matchScore].
  int wholeWordScore(String query) => plainWords(
    query,
  ).intersection(plainWords('$statement ${reason ?? ''}')).length;

  /// Whether at least one content word of [query] matches. A query with no
  /// content words matches everything.
  bool matches(String query) =>
      plainWords(query).isEmpty || matchScore(query) > 0;

  /// The day this decision holds from, else the day it was recorded.
  String get since =>
      validFrom ?? recordedAt?.toIso8601String().substring(0, 10) ?? '';
}

/// One human decision row from [factDecisionsPath].
class FactDecision {
  const FactDecision(this.fact, this.decision, this.hash, this.at);
  final String fact, decision, hash, at;

  Map<String, Object> toJson() => {
    'at': at,
    'fact': fact,
    'decision': decision,
    'hash': hash,
    'by': 'human',
  };

  static FactDecision? fromJson(Object? json) {
    if (json is! Map) return null;
    final fact = json['fact'], decision = json['decision'];
    final hash = json['hash'], at = json['at'];
    if (fact is! String ||
        !factDecisions.contains(decision) ||
        hash is! String ||
        at is! String) {
      return null;
    }
    return FactDecision(fact, decision as String, hash, at);
  }
}

/// Reads decision rows (bad lines skipped), oldest first.
List<FactDecision> parseFactDecisions(String text) => [
  for (final line in const LineSplitter().convert(text))
    if (line.trim().isNotEmpty) ?_decode(line),
];

FactDecision? _decode(String line) {
  try {
    return FactDecision.fromJson(jsonDecode(line));
  } catch (_) {
    return null;
  }
}

/// Whether [value] is a real calendar day `YYYY-MM-DD` (not `2026-02-31`,
/// which DateTime would roll over).
bool isFactDay(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
  final d = DateTime.tryParse(value);
  return d != null && d.toIso8601String().startsWith(value);
}

String? _day(String? value) => value != null && isFactDay(value) ? value : null;

/// Whether [fact] is memory on [day]: with [asOf] false (today), its latest
/// decision accepted this exact content; with [asOf] true, the latest
/// decision made on or before [day] accepted the record's current content
/// (or that content before an end date was set: `supersede --by`). Either
/// way the fact must be valid on [day].
bool factIsMemoryOn(
  AgentFact fact,
  List<FactDecision> decisions,
  String day, {
  bool asOf = false,
}) {
  if (!fact.validOn(day)) return false;
  if (!asOf) return factStatus(fact, decisions) == 'accepted';
  final rows = decisions.where(
    // `at` starts with its day; a row without a full one is later than any.
    (d) =>
        d.fact == fact.id &&
        d.at.length >= 10 &&
        d.at.substring(0, 10).compareTo(day) <= 0,
  );
  if (rows.isEmpty || rows.last.decision != 'accepted') return false;
  // A record edited since that decision is not what was accepted then.
  return rows.last.hash == fact.contentHash || rows.last.hash == fact.openHash;
}

/// Where a fact stands: `accepted` only when the latest human decision on it
/// accepted this exact content; `edited` when it was decided on and changed
/// since; otherwise the latest decision, or `proposed`. A status property on
/// the record itself is never read.
String factStatus(AgentFact fact, List<FactDecision> decisions) {
  final mine = decisions.where((d) => d.fact == fact.id).toList();
  if (mine.isEmpty) return 'proposed';
  final last = mine.last;
  if (last.hash != fact.contentHash) return 'edited';
  return last.decision;
}

/// How a recalled fact's sources stand right now.
class FactVerdict {
  const FactVerdict(this.label, this.checks, {this.heldBy = const []});

  /// `same`, `changed`, `missing`, or `unchecked` (nothing could be checked).
  final String label;
  final Map<String, FactCheck> checks;

  /// Ids of cited notes whose passage the person changed or removed. Such a
  /// decision is not given to an agent, not even with a label: showing an old
  /// text with a warning does not stop it from being used (SL.9). Code
  /// changes all the time and is no correction, so it only labels.
  final List<String> heldBy;
  bool get held => heldBy.isNotEmpty;

  /// Sort key: same first, then unchecked, changed, missing.
  int get rank =>
      const ['same', 'unchecked', 'changed', 'missing'].indexOf(label);
}

/// Checks [fact]'s citations. [maps] holds the saved map per lower-case
/// `owner/name` (missing = not mapped); [passages] the passage fingerprints
/// of each cited note (missing = no such note here), or null when nothing here
/// can tell. Age never changes the verdict.
FactVerdict verifyFact(
  AgentFact fact, {
  required Map<String, RepoMap> maps,
  required Map<String, Set<String>>? passages,
}) {
  final checks = <String, FactCheck>{
    for (final bad in fact.badCites) bad: FactCheck.missing,
  };
  for (final cite in fact.cites) {
    checks['$cite'] = cite.isNote
        ? _checkNote(passages, cite.note!, fact.shas['$cite'])
        : checkCodeCitation(
            cite,
            maps[cite.repo!.toLowerCase()],
            sha: fact.shas['$cite'],
          );
  }
  final worst = checks.values.fold(
    FactCheck.same,
    (a, b) => b.index > a.index ? b : a,
  );
  final label =
      checks.isEmpty || checks.values.every((c) => c == FactCheck.unknown)
      ? 'unchecked'
      : switch (worst) {
          FactCheck.missing => 'missing',
          FactCheck.changed => 'changed',
          _ => 'same',
        };
  return FactVerdict(
    label,
    checks,
    heldBy: [
      for (final cite in fact.cites)
        if (cite.isNote &&
            (checks['$cite'] == FactCheck.changed ||
                checks['$cite'] == FactCheck.missing))
          cite.note!,
    ],
  );
}

FactCheck _checkNote(
  Map<String, Set<String>>? passages,
  String id,
  String? sha,
) {
  if (passages == null) return FactCheck.unknown;
  final now = passages[id];
  if (now == null) return FactCheck.missing;
  if (sha == null) return FactCheck.unknown;
  return now.contains(sha) ? FactCheck.same : FactCheck.changed;
}

/// What an agent reads in place of [count] decisions held back.
String heldBackLine(int count) =>
    'Held back: $count ${count == 1 ? 'decision rests' : 'decisions rest'} '
    'on text the user changed or removed.';

/// Ids of the notes [facts] cite.
Set<String> citedNotes(Iterable<AgentFact> facts) => {
  for (final fact in facts)
    for (final cite in fact.cites) ?cite.note,
};

/// A record id for a new fact: `fact-<yyyymmdd-hhmmss>-<slug>`, at most 80
/// characters and valid for owned records.
String newFactId(String statement, DateTime now) {
  String two(int v) => v.toString().padLeft(2, '0');
  final stamp =
      '${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}${two(now.second)}';
  final base = 'fact-$stamp';
  final slug = slugify(statement, max: 80 - base.length - 1);
  return slug.isEmpty ? base : '$base-$slug';
}

/// Loads readable saved repository maps, keyed by lower-case repository name.
Future<Map<String, RepoMap>> loadRepoMaps(
  VaultStorage storage, [
  Set<String>? repos,
]) async {
  final maps = <String, RepoMap>{};
  for (final entry in await storage.list(path: repoMapDir)) {
    if (entry.isDirectory || !entry.path.endsWith('.json')) continue;
    final name = entry.path.split('/').last;
    final key = name
        .replaceFirst(RegExp(r'\.json$'), '')
        .replaceFirst('__', '/')
        .toLowerCase();
    if (repos != null && !repos.contains(key)) continue;
    try {
      maps[key] = RepoMap.decode(await storage.readText(entry.path));
    } catch (_) {
      // A damaged map counts as no map.
    }
  }
  return maps;
}

const plainStopWords = {
  'a', 'an', 'and', 'are', 'by', 'do', 'does', 'for', 'from', 'how', 'in', //
  'into', 'is', 'it', 'its', 'of', 'on', 'or', 'the', 'this', 'that', 'to', //
  'what', 'when', 'where', 'which', 'who', 'why', 'with',
};

/// Lowercase content words of [text] (explore's free text and recall), camelCase and snake_case split, a plural `s`
/// dropped, stop words left out.
Set<String> plainWords(String text) => {
  for (final w
      in text
          .replaceAllMapped(
            RegExp(r'([a-z0-9])([A-Z])'),
            (m) => '${m[1]} ${m[2]}',
          )
          .toLowerCase()
          .split(RegExp(r'[^a-z0-9]+')))
    if (w.length > 1 && !plainStopWords.contains(w))
      w.length > 3 && w.endsWith('s') && !w.endsWith('ss')
          ? w.substring(0, w.length - 1)
          : w,
};

/// Repositories that moved on GitHub: old lower-case `owner/name` to the new
/// one. GitHub redirects the old address, and decisions that cite it stay
/// true, so both names mean one repository.
const movedRepositories = {'berlogabob/typstseq': 'anthorum/anthorum'};

/// [repo] (lower-case `owner/name`) under its newest name.
String sameRepository(String repo) => movedRepositories[repo] ?? repo;
