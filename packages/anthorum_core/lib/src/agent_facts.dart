// Agent memory decisions (ADR 0009): small owned records of kind `fact` that
// say what was decided and why, cite the code or notes it is about, and count
// as memory only after a human decision row that hashes their exact text.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'repo_map.dart';
import 'scanner.dart';
import 'storage.dart';

/// Record kind of a fact: `notes/records/fact/<id>.typ`.
const factKind = 'fact';

/// Human decisions on facts, one JSON row per decision, appended only by
/// `anthorum facts` (never by an MCP tool).
const factDecisionsPath = '_system/decisions/facts.jsonl';

/// Decisions a human can record on a fact.
const factDecisions = ['accepted', 'retracted', 'superseded'];

/// One citation: `owner/name[@commit]:path[#declaration]` for code, or
/// `note:<id>` for a vault note.
class FactCitation {
  const FactCitation.code({
    required String this.repo,
    required String this.path,
    this.decl,
    this.commit,
  }) : note = null;
  const FactCitation.note(String this.note)
    : repo = null,
      path = null,
      decl = null,
      commit = null;

  final String? repo, path, decl, commit, note;

  static final _code = RegExp(
    r'^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)(?:@([0-9a-fA-F]{7,40}))?:([^#\s][^#]*?)(?:#([^\s#]+))?$',
  );

  /// Parses a citation, or returns null when it has neither shape.
  static FactCitation? parse(String text) {
    final value = text.trim();
    if (value.startsWith('note:')) {
      final id = value.substring(5).trim();
      return id.isEmpty || id.contains(RegExp(r'\s'))
          ? null
          : FactCitation.note(id);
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
/// it no longer holds.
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
    this.source,
    this.agent,
    this.recordedAt,
    this.cites = const [],
    this.citeTexts = const [],
    this.badCites = const [],
    this.shas = const {},
  });

  final String id, path, statement;
  final String? reason, source, agent;
  final DateTime? recordedAt;
  final List<FactCitation> cites;

  /// Citation texts as written, in order (hashed with the statement).
  final List<String> citeTexts;

  /// Citation texts that did not parse; they count as missing.
  final List<String> badCites;

  /// Cited file content hash per citation text, when known.
  final Map<String, String> shas;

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
    final hashes = list('cite_shas');
    return AgentFact(
      id: id,
      path: path,
      statement: text('statement') ?? title,
      reason: text('reason'),
      source: text('source'),
      agent: text('agent') ?? text('owner'),
      recordedAt: DateTime.tryParse(text('recorded_at') ?? ''),
      cites: cites,
      citeTexts: texts,
      badCites: bad,
      shas: {
        for (var i = 0; i < texts.length && i < hashes.length; i++)
          if (RegExp(r'^[0-9a-f]{16}$').hasMatch(hashes[i]))
            texts[i]: hashes[i],
      },
    );
  }

  /// sha256 over the statement, reason, citations and their hashes: what a
  /// human decision is about. Any edit makes earlier decisions not apply.
  String get contentHash => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            statement,
            reason ?? '',
            citeTexts,
            [for (final t in citeTexts) shas[t] ?? ''],
          ]),
        ),
      )
      .toString();

  /// Repositories this fact cites.
  Set<String> get repos => {
    for (final c in cites)
      if (!c.isNote) c.repo!.toLowerCase(),
  };

  /// Whether every word of [query] appears in the statement, reason or
  /// citations (case ignored). An empty query matches.
  bool matches(String query) {
    final hay = [
      statement,
      reason ?? '',
      ...cites.map((c) => '$c'),
    ].join(' ').toLowerCase();
    return query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .every(hay.contains);
  }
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
  const FactVerdict(this.label, this.checks);

  /// `same`, `changed`, `missing`, or `unchecked` (nothing could be checked).
  final String label;
  final Map<String, FactCheck> checks;

  /// Sort key: same first, then unchecked, changed, missing.
  int get rank =>
      const ['same', 'unchecked', 'changed', 'missing'].indexOf(label);
}

/// Checks [fact]'s citations. [maps] holds the saved map per lower-case
/// `owner/name` (missing = not mapped); [noteExists] says whether a cited
/// note id exists. Age never changes the verdict.
FactVerdict verifyFact(
  AgentFact fact, {
  required Map<String, RepoMap> maps,
  required bool Function(String id) noteExists,
}) {
  final checks = <String, FactCheck>{
    for (final bad in fact.badCites) bad: FactCheck.missing,
  };
  for (final cite in fact.cites) {
    checks['$cite'] = cite.isNote
        ? (noteExists(cite.note!) ? FactCheck.same : FactCheck.missing)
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
  return FactVerdict(label, checks);
}

/// A record id for a new fact: `fact-<yyyymmdd-hhmmss>-<slug>`, at most 80
/// characters and valid for owned records.
String newFactId(String statement, DateTime now) {
  String two(int v) => v.toString().padLeft(2, '0');
  final stamp =
      '${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}${two(now.second)}';
  final slug = statement
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  final base = 'fact-$stamp';
  if (slug.isEmpty) return base;
  final room = 80 - base.length - 1;
  final cut = slug.length <= room ? slug : slug.substring(0, room);
  return '$base-${cut.replaceAll(RegExp(r'-+$'), '')}';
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

/// Loads fact records from the vault.
Future<List<AgentFact>> loadVaultFacts(VaultStorage storage) async {
  final facts = <AgentFact>[];
  for (final entry in await storage.list(path: 'notes/records/$factKind')) {
    if (entry.isDirectory || !entry.path.endsWith('.typ')) continue;
    final note = scanNote(entry.path, await storage.readText(entry.path));
    if (note.kind != factKind) continue;
    facts.add(
      AgentFact.fromRecord(
        id: note.id,
        path: entry.path,
        title: note.title,
        properties: note.properties,
      ),
    );
  }
  facts.sort((a, b) => a.id.compareTo(b.id));
  return facts;
}

/// Loads human fact decisions, skipping malformed rows.
Future<List<FactDecision>> loadVaultFactDecisions(VaultStorage storage) async {
  if (!await storage.exists(factDecisionsPath)) return [];
  return parseFactDecisions(await storage.readText(factDecisionsPath));
}
