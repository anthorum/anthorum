// Agent memory facts (ADR 0009): small owned records of kind `fact` that cite
// pinned code or notes, checked against the saved repo map whenever they are
// recalled.

import 'repo_map.dart';

/// Record kind of a fact: `notes/records/fact/<id>.typ`.
const factKind = 'fact';

/// A fact not used or verified for this long is labelled stale (Copilot
/// Memory's period; a logged starting value, not a measured one).
const factStaleAfter = Duration(days: 28);

/// Where recall remembers the last day each fact checked out, so staleness
/// does not need a note write on every read.
const factsSeenPath = '_system/derived/facts-seen.json';

const factStatuses = ['proposed', 'accepted', 'superseded', 'retracted'];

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
enum FactCheck { ok, unknown, changed, broken }

/// Checks a code citation against the repository's saved map (null when the
/// repository is not mapped).
FactCheck checkCodeCitation(FactCitation cite, RepoMap? map) {
  if (cite.isNote) throw ArgumentError('not a code citation');
  if (map == null) return FactCheck.unknown;
  final file = map.files.where((f) => f.path == cite.path).firstOrNull;
  if (file == null) return FactCheck.broken;
  if (cite.decl != null && !file.defs.any((d) => d.name == cite.decl)) {
    return FactCheck.broken;
  }
  final pin = cite.commit, now = map.commit;
  if (pin == null || now == null || now.startsWith(pin)) return FactCheck.ok;
  // The map moved on since the fact was written. Its last change says which
  // files differ from the previous pin; only when that pin is the fact's and
  // the (capped) list is complete is "not listed" proof of "not changed".
  final change = map.change;
  if (change == null ||
      change.from == null ||
      !change.from!.startsWith(pin) ||
      change.changed.length < change.changedCount) {
    return FactCheck.changed;
  }
  return change.changed.contains(cite.path) ? FactCheck.changed : FactCheck.ok;
}

/// A fact read from its record page.
class AgentFact {
  AgentFact({
    required this.id,
    required this.path,
    required this.statement,
    required this.status,
    this.reason,
    this.source,
    this.agent,
    this.recordedAt,
    this.lastVerified,
    this.cites = const [],
    this.badCites = const [],
  });

  final String id, path, statement, status;
  final String? reason, source, agent;
  final DateTime? recordedAt, lastVerified;
  final List<FactCitation> cites;

  /// Citation texts that did not parse; they count as broken.
  final List<String> badCites;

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

    final raw = properties['cites'];
    final texts = raw is String
        ? [raw]
        : raw is List
        ? [for (final v in raw) '$v']
        : const <String>[];
    final cites = <FactCitation>[], bad = <String>[];
    for (final t in texts.where((t) => t.trim().isNotEmpty)) {
      final cite = FactCitation.parse(t);
      cite == null ? bad.add(t) : cites.add(cite);
    }
    final status = text('status');
    return AgentFact(
      id: id,
      path: path,
      statement: text('statement') ?? title,
      status: factStatuses.contains(status) ? status! : 'proposed',
      reason: text('reason'),
      source: text('source'),
      agent: text('agent') ?? text('owner'),
      recordedAt: DateTime.tryParse(text('recorded_at') ?? ''),
      lastVerified: DateTime.tryParse(text('last_verified') ?? ''),
      cites: cites,
      badCites: bad,
    );
  }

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

/// How a recalled fact stands right now.
class FactVerdict {
  const FactVerdict(this.label, this.checks, {this.stale = false});

  /// `ok`, `changed`, `broken`, or `unchecked` (no citation could be checked).
  final String label;
  final Map<String, FactCheck> checks;
  final bool stale;

  /// Sort key: ok first, then unchecked, changed, broken; stale after fresh.
  int get rank =>
      const ['ok', 'unchecked', 'changed', 'broken'].indexOf(label) * 2 +
      (stale ? 1 : 0);

  String get tag => stale && label == 'ok' ? 'stale' : label;
}

/// Checks [fact]'s citations. [maps] holds the saved map per lower-case
/// `owner/name` (missing = not mapped); [noteExists] says whether a cited
/// note id exists. [seen] is the last day the fact checked out, if any.
FactVerdict verifyFact(
  AgentFact fact, {
  required Map<String, RepoMap> maps,
  required bool Function(String id) noteExists,
  DateTime? seen,
  required DateTime now,
}) {
  final checks = <String, FactCheck>{
    for (final bad in fact.badCites) bad: FactCheck.broken,
  };
  for (final cite in fact.cites) {
    checks['$cite'] = cite.isNote
        ? (noteExists(cite.note!) ? FactCheck.ok : FactCheck.broken)
        : checkCodeCitation(cite, maps[cite.repo!.toLowerCase()]);
  }
  final worst = checks.values.fold(
    FactCheck.ok,
    (a, b) => b.index > a.index ? b : a,
  );
  final label =
      checks.isEmpty || checks.values.every((c) => c == FactCheck.unknown)
      ? 'unchecked'
      : switch (worst) {
          FactCheck.broken => 'broken',
          FactCheck.changed => 'changed',
          _ => 'ok',
        };
  final last = [fact.lastVerified, fact.recordedAt, seen]
      .whereType<DateTime>()
      .fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
  return FactVerdict(
    label,
    checks,
    stale: last != null && now.difference(last) > factStaleAfter,
  );
}

/// A record id for a new fact: `fact-<yyyymmdd-hhmmss>-<slug>`, at most 80
/// characters and valid for `upsert_record`.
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
