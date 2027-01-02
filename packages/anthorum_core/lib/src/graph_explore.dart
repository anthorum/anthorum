// `explore` (docs/graph-format.md, "Explore"): one node of the vault or code
// graph with its claims grouped by relation, in a token budget. Reads only.

import 'dart:math' as math;

import 'agent_facts.dart';
import 'enrich.dart' show enrichFeedbackDir;
import 'fact_store.dart';
import 'file_users.dart';
import 'graph.dart' show kConceptMinNotes, tagToNotes;
import 'graph_claims.dart';
import 'graph_paths.dart';
import 'graph_repo_claims.dart';
import 'maintenance.dart';
import 'models.dart';
import 'ontology.dart' show ontologyDir;
import 'passages.dart';
import 'repo_checkout.dart';
import 'repo_map.dart';
import 'standing_claims.dart';
import 'storage.dart';
import 'test_reach.dart';
import 'vault.dart' show AnthorumVaultPaths;

/// Everything explore reads, loaded once; the MCP server keeps it between
/// calls ([ExploreCache]).
class ExploreData {
  ExploreData({
    required this.index,
    required this.indexDate,
    required this.claims,
    required this.maps,
    required this.mapDates,
    required this.facts,
    required this.decisions,
  }) {
    for (final c in claims) {
      (outgoing[c.s] ??= []).add(c);
      (incoming[c.o] ??= []).add(c);
    }
    for (final note in index?.notes ?? const <NoteRef>[]) {
      notes[note.id.isEmpty ? note.path : note.id] = note;
    }
    for (final map in maps.values) {
      for (final file in map.files) {
        files['${map.repo}:${file.path}'] = file;
        for (final def in [...file.defs, ...file.members]) {
          if (def.kind == 'heading') continue;
          final id = '${map.repo}:${file.path}#${def.name}';
          defs.putIfAbsent(id, () => def);
          defFiles.putIfAbsent(id, () => file.path);
        }
      }
    }
  }

  final VaultIndex? index;
  final String? indexDate;
  final List<Claim> claims;
  final Map<String, RepoMap> maps;
  final Map<String, String?> mapDates;
  final List<AgentFact> facts;
  final List<FactDecision> decisions;
  final outgoing = <String, List<Claim>>{}, incoming = <String, List<Claim>>{};
  final notes = <String, NoteRef>{};
  final files = <String, RepoFile>{};
  final defs = <String, RepoDef>{};
  final defFiles = <String, String>{};

  /// The passages of the notes the decisions cite, read again for each
  /// answer: a correction counts before the index is rebuilt.
  var passages = <String, Set<String>>{};

  Future<void> readPassages(VaultStorage storage) async =>
      passages = await readPassageShas(storage, citedNotes(facts));

  /// Note path to its number of open tasks.
  late final openTasks = openTasksByPage(index?.tasks ?? const []);

  /// What `to` and `near` walk. Only nodes that are really here: an id that
  /// only a claim names (a missing page, a page closed to this reader) is never
  /// passed through.
  late final ways = GraphWays<String>(_steps());

  Iterable<({String from, String to, String by})> _steps() sync* {
    final papers = <String, String>{}, ids = <String, String>{};
    for (final MapEntry(key: id, value: note) in notes.entries) {
      ids[note.path] = id;
      if (note.properties['citekey'] case final String key when key != '') {
        papers['cite:$key'] = id;
      }
    }
    bool here(String id) =>
        notes.containsKey(id) ||
        files.containsKey(id) ||
        defs.containsKey(id) ||
        maps.containsKey(id.toLowerCase());
    for (final c in claims) {
      if (!const {'extracted', 'inferred'}.contains(c.sure) || !here(c.s)) {
        continue;
      }
      final to = papers[c.o] ?? c.o;
      if (here(to) || c.r == 'cites' || c.r == 'about') {
        yield (from: c.s, to: to, by: c.r);
      }
    }
    if (index case final index?) {
      for (final MapEntry(key: tag, value: paths) in tagToNotes(
        index,
      ).entries) {
        if (paths.length < kConceptMinNotes) continue;
        for (final path in paths) {
          if (ids[path] case final id?) {
            yield (from: id, to: '#$tag', by: 'tag');
          }
        }
      }
    }
  }

  int count(String id) =>
      (outgoing[id]?.length ?? 0) + (incoming[id]?.length ?? 0);
}

String _day(DateTime? t) => t?.toIso8601String().substring(0, 10) ?? '';

Future<ExploreData> loadExploreData(VaultStorage storage) async {
  final index = await loadVaultIndex(storage);
  final maps = await loadRepoMaps(storage);
  final mapDates = <String, String?>{};
  for (final e in maps.entries) {
    final file = await storage.stat(
      '$repoMapDir/${e.value.repo.replaceFirst('/', '__')}.json',
    );
    mapDates[e.key] = e.value.at ?? (file == null ? null : _day(file.modified));
  }
  final indexFile = await storage.stat(AnthorumVaultPaths.index);
  final data = ExploreData(
    index: index,
    indexDate: indexFile == null ? null : _day(indexFile.modified),
    claims: [
      ...index == null
          ? await standingClaims(
              storage,
              (await readVaultClaims(storage)).map((e) => e.claim),
            )
          : await allClaims(storage, index),
      for (final map in maps.values) ...repoMapUseClaims(map, at: map.at ?? ''),
    ],
    maps: maps,
    mapDates: mapDates,
    facts: await readFactRecords(storage),
    decisions: await readFactDecisions(storage),
  );
  await data.readPassages(storage);
  return data;
}

/// Keeps [ExploreData] until the saved index, a claim file, a repo map, a
/// fact or a decision changes (size, date or number of files).
class ExploreCache {
  String? _stamp;
  ExploreData? _data;

  Future<ExploreData> load(VaultStorage storage) async {
    final parts = <String>[];
    for (final path in [AnthorumVaultPaths.index, factDecisionsPath]) {
      final s = await storage.stat(path);
      parts.add('${s?.size}:${s?.modified?.microsecondsSinceEpoch}');
    }
    for (final dir in [
      graphClaimsDir,
      graphModelClaimsDir,
      repoMapDir,
      'notes/records/$factKind',
      enrichFeedbackDir,
      ontologyDir,
    ]) {
      final entries = await storage.list(path: dir);
      // Any rewrite moves the sum, even one dated before another file.
      var sum = 0;
      for (final e in entries) {
        sum += (e.modified?.microsecondsSinceEpoch ?? 0) + (e.size ?? 0);
      }
      parts.add('${entries.length}:$sum');
    }
    // A corrected note takes the claims on its old words away at once.
    final quoted = {
      for (final e in await readVaultClaims(storage, dir: graphModelClaimsDir))
        ?quotedNote(e.claim),
    };
    for (final notes in (await readNotesById(storage, quoted)).values) {
      for (final note in notes) {
        parts.add('${note.path}:${note.source.hashCode}');
      }
    }
    final stamp = parts.join('|');
    if (stamp != _stamp || _data == null) {
      _data = await loadExploreData(storage);
      _stamp = stamp;
    } else {
      await _data!.readPassages(storage);
    }
    return _data!;
  }
}

const _headings = {
  'links_to': ('links to', 'linked from'),
  'mentions': ('mentions', 'mentioned in'),
  'calls': ('calls', 'called by'),
  'uses_type': ('uses type', 'type used by'),
  'reads': ('reads', 'read by'),
  'imports': ('imports', 'imported by'),
  'runs': ('runs', 'run by'),
  'names': ('names', 'named in'),
  'declares': ('declares', 'declared in'),
  'part_of': ('part of', 'has parts'),
  'about': ('about', 'subject of'),
  'cites': ('cites', 'cited by'),
  'tag': ('has the tag', 'is the tag of'),
};

final _codeId = RegExp(
  r'^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)(?::([^#]+)(?:#(.+))?)?$',
);

Future<String> exploreGraph(
  VaultStorage storage, {
  required String what,
  int depth = 1,
  String? relation,
  int budget = 1500,
  String? to,
  bool near = false,
  ExploreCache? cache,
  Iterable<String>? checkoutDirs,
}) async {
  final data = cache == null
      ? await loadExploreData(storage)
      : await cache.load(storage);
  if (to != null) return wayText(data, from: what, to: to, budget: budget);
  if (near) return closeText(data, what: what, budget: budget);
  return exploreText(
    data,
    what: what,
    depth: depth,
    relation: relation,
    budget: budget,
    checkouts: checkoutDirs == null
        ? null
        : await findRepoCheckouts(data.maps, checkoutDirs),
  );
}

String _kindOf(ExploreData data, String id) {
  if (data.notes[id] case final note?) return note.kind;
  if (id.startsWith('?')) return 'unresolved';
  if (id.startsWith('cite:')) return 'work';
  final m = _codeId.firstMatch(id);
  if (m == null) return 'node';
  return m[3] != null
      ? 'declaration'
      : m[2] != null
      ? 'file'
      : 'repository';
}

String? _placeOf(ExploreData data, String id) {
  if (data.notes[id] case final note?) return note.path;
  if (data.defs[id] case final def?) {
    return '${data.defFiles[id]}:${def.line}';
  }
  return null;
}

/// The one node [query] names, or the answer that says which it could be.
({String? id, bool guess, String other}) _theOne(
  ExploreData data,
  String query,
) {
  final (candidates, guess: guess) = _resolve(data, query);
  if (candidates.isEmpty) {
    final nearest = 'Nearest names: ${_nearest(data, query).join(', ')}';
    final hits = _wordMatches(data, query);
    if (hits.isEmpty) {
      return (
        id: null,
        guess: guess,
        other: 'Nothing matches "$query". $nearest',
      );
    }
    return (
      id: null,
      guess: guess,
      other: [
        'No node is named "$query". Word matches (not graph facts):',
        for (final (id, words) in hits)
          '- $id  (${_kindOf(data, id)}${_placeOf(data, id) == null ? '' : ', ${_placeOf(data, id)}'}; ${words.join(', ')})',
        'Call explore again with one of these ids. $nearest',
      ].join('\n'),
    );
  }
  if (candidates.length > 1) {
    final top = candidates.toList()
      ..sort((a, b) {
        final c = data.count(b).compareTo(data.count(a));
        return c != 0 ? c : a.compareTo(b);
      });
    final listed = top.take(8).toList();
    final (inside, show) = _shortIds(listed);
    return (
      id: null,
      guess: guess,
      other: [
        guess
            ? 'No node is named "$query"; these names contain it:'
            : 'Several nodes match "$query":',
        ?inside,
        for (final id in listed)
          '- ${show(id)}  (${_kindOf(data, id)}${_placeOf(data, id) == null ? '' : ', ${_placeOf(data, id)}'})',
        'Call explore again with one of these ids',
      ].join('\n'),
    );
  }
  return (id: candidates.single, guess: guess, other: '');
}

/// What [id] is called in a way: a note's title beside its id.
String _lineOf(ExploreData data, String id, String Function(String) show) =>
    data.notes[id] == null
    ? show(id)
    : '$id  ${data.notes[id]!.title}${_stateOf(data, id)}';

/// Open tasks and the last change of a note, as far as known.
String _stateOf(ExploreData data, String id) {
  final note = data.notes[id]!;
  final open = data.openTasks[note.path] ?? 0;
  return [
    if (open > 0) ' · $open open ${open == 1 ? 'task' : 'tasks'}',
    if (note.modifiedMillis case final at?)
      ' · changed ${_day(DateTime.fromMillisecondsSinceEpoch(at, isUtc: true))}',
  ].join();
}

/// `explore` with `to`: the way from one node to another, a line per node and
/// the relation between two lines.
String wayText(
  ExploreData data, {
  required String from,
  required String to,
  int budget = 1500,
}) {
  final a = _theOne(data, from.trim()), b = _theOne(data, to.trim());
  if (a.id == null) return 'Where it starts is not clear. ${a.other}';
  if (b.id == null) return 'Where it ends is not clear. ${b.other}';
  final way = data.ways.between(a.id!, b.id!);
  final (inside, show) = _shortIds([
    a.id!,
    b.id!,
    for (final step in way ?? const <WayStep<String>>[]) step.to,
  ]);
  final ends = '${show(a.id!)} to ${show(b.id!)}';
  if (way == null) return [?inside, 'No way from $ends'].join('\n');
  if (way.isEmpty) {
    return [?inside, '${show(a.id!)}: both are the same'].join('\n');
  }
  final room = budget.clamp(200, 10000) * 4;
  final out = [
    ?inside,
    'From $ends, ${way.length} ${way.length == 1 ? 'step' : 'steps'}:',
    '- ${_lineOf(data, a.id!, show)}',
  ];
  var used = out.fold(0, (n, l) => n + l.length + 1);
  for (final (i, step) in way.indexed) {
    final names = _headings[step.by] ?? (step.by, '${step.by} (incoming)');
    final line =
        '  ${step.forward ? names.$1 : names.$2}\n'
        '- ${_lineOf(data, step.to, show)}';
    if (used + line.length + 30 > room) {
      out.add('... ${way.length - i} more steps');
      break;
    }
    used += line.length + 1;
    out.add(line);
  }
  return out.join('\n');
}

/// `explore` with `near`: what shares the most with a node and is not linked
/// to it. For a note only notes, each with its open tasks and last change.
String closeText(ExploreData data, {required String what, int budget = 1500}) {
  final (:id, guess: _, :other) = _theOne(data, what.trim());
  if (id == null) return other;
  final note = data.notes.containsKey(id);
  final close = data.ways.closeTo(
    id,
    limit: 20,
    keep: (other) => note
        ? data.notes.containsKey(other)
        : data.files.containsKey(other) || data.defs.containsKey(other),
  );
  final (inside, show) = _shortIds([
    id,
    for (final c in close) ...[c.id, ...c.shared.take(3)],
  ]);
  if (close.isEmpty) {
    return [
      ?inside,
      'Nothing is close to ${show(id)} without a link',
    ].join('\n');
  }
  final room = budget.clamp(200, 10000) * 4;
  final out = [?inside, 'Close to ${show(id)}, not linked with it:'];
  var used = out.fold(0, (n, l) => n + l.length + 1);
  for (final (i, c) in close.indexed) {
    final more = c.shared.length - 3;
    final line =
        '- ${_lineOf(data, c.id, show)} · in common: '
        '${c.shared.take(3).map(show).join(', ')}${more > 0 ? ', +$more' : ''}';
    if (used + line.length + 30 > room) {
      out.add('... ${close.length - i} more');
      break;
    }
    used += line.length + 1;
    out.add(line);
  }
  return out.join('\n');
}

/// [exploreGraph] on data already loaded.
/// With [checkouts] (from [findRepoCheckouts]) the first line of a repository
/// answer also says whether the map is stale against the checkout on disk,
/// or that no checkout was found.
String exploreText(
  ExploreData data, {
  required String what,
  int depth = 1,
  String? relation,
  int budget = 1500,
  Map<String, RepoCheckout>? checkouts,
}) {
  final query = what.trim();
  final room = budget.clamp(200, 10000) * 4;

  RepoMap? mapOf(String id) {
    final m = _codeId.firstMatch(id);
    return m == null ? null : data.maps[m[1]!.toLowerCase()];
  }

  // a. Resolve.
  final (:id, :guess, :other) = _theOne(data, query);
  if (id == null) return other;
  // A type that uses its own members says nothing new about the type.
  bool ownMember(Claim c) => c.s == id && c.o.startsWith('$id.');
  final around = {
    for (final c in [...?data.outgoing[id], ...?data.incoming[id]])
      if (!ownMember(c)) c.key: c,
  }.values.toList();
  final (inside, show) = _shortIds([
    id,
    for (final c in around) ...[c.s, c.o, ...?c.maybe],
  ]);

  // b. Freshness, c. header.
  final out = <String>[];
  final map = mapOf(id);
  final codeSource = RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+:');
  if (map != null) {
    final line = repoMapFreshness(
      map,
      date: data.mapDates[map.repo.toLowerCase()],
    );
    out.add(
      checkouts == null
          ? line
          : '$line; ${repoCheckoutNote(map, checkouts[map.repo.toLowerCase()])}',
    );
  }
  if (data.notes.containsKey(id) ||
      around.any((c) => !codeSource.hasMatch(c.src.id))) {
    out.add(
      data.indexDate == null
          ? 'Vault index: none saved'
          : 'Vault index as of ${data.indexDate}',
    );
  }
  if (inside != null) out.add(inside);
  if (guess) {
    out.add('No node is named "$query". A guess, the only name with it:');
  }
  out.add('${show(id)}  ${_kindOf(data, id)}');
  final m = _codeId.firstMatch(id);
  if (data.notes[id] case final note?) {
    out.add('${note.title} - ${note.path}');
  } else if (data.defs[id] case final def?) {
    out.add('${def.kind} ${def.name} - ${_placeOf(data, id)}');
    final members = [
      for (final d
          in data.files[id.split('#').first]?.members ?? const <RepoDef>[])
        if (d.name.startsWith('${def.name}.'))
          d.name.substring(def.name.length + 1),
    ];
    if (members.isNotEmpty) {
      out.add(
        'members: ${members.take(12).join(', ')}'
        '${members.length > 12 ? ', +${members.length - 12}' : ''}',
      );
    }
  } else if (data.files[id] case final file?) {
    out.add('${file.lang}, ${file.lines} lines, area ${file.area}');
  } else if (map != null && m![2] == null) {
    out.add('${map.files.length} files mapped');
  }

  // d. Decisions citing the node (or its file).
  bool cites(FactCitation c) {
    if (c.isNote) return c.note == id;
    if (m == null || c.repo!.toLowerCase() != m[1]!.toLowerCase()) {
      return false;
    }
    if (m[2] == null) return true;
    return c.path == m[2] && (m[3] == null || c.decl == null || c.decl == m[3]);
  }

  final cited = data.facts.where((f) => f.cites.any(cites)).toList();
  final accepted = [
    for (final f in cited)
      if (factStatus(f, data.decisions) == 'accepted') f,
  ];
  final waiting = cited
      .where(
        (f) => ['proposed', 'edited'].contains(factStatus(f, data.decisions)),
      )
      .length;
  if (accepted.isNotEmpty) {
    // Decisions take at most half the budget.
    var size = out.fold(0, (n, l) => n + l.length + 1);
    final lines = <String>[];
    var held = 0;
    for (final f in accepted) {
      final v = verifyFact(f, maps: data.maps, passages: data.passages);
      if (v.held) {
        held++;
        continue;
      }
      final line = '- [${v.label}] ${f.statement} · ${f.id}';
      if (size + line.length + 60 > room ~/ 2) break;
      size += line.length + 1;
      lines.add(line);
    }
    if (lines.isNotEmpty) {
      out.add('Decisions (accepted):');
      out.addAll(lines);
    }
    if (held > 0) out.add(heldBackLine(held));
    final more = accepted.length - lines.length - held;
    if (more > 0) out.add('... $more more decisions (anthorum recall)');
  }
  if (waiting > 0) out.add('Not yet decided: $waiting');

  // e. Groups. A file lists who really uses it, through parts and exports; the
  // plain importers are there with relation=imports.
  final users = <String>[];
  if (data.files[id] case final file? when map != null) {
    users.addAll(FileUsers(map).of(file.path).map((p) => '${map.repo}:$p'));
    final tests = TestWalk(map, testSources: const {})
        .reaching([file.path])
        .where((p) => p.endsWith('_test.dart') && p != file.path)
        .length;
    if (tests > 0) out.add('tests that reach it: $tests');
  }
  final groups = <(String, String), Map<String, String>>{};
  String marker(Claim c, String other) => c.sure == 'ambiguous'
      ? '  (one of: ${(c.maybe ?? const []).map(show).join(', ')})'
      : other.startsWith('?')
      ? (c.why == null || c.why == 'target not found'
            ? '  (not found)'
            : '  (${c.why})')
      : c.sure == 'inferred'
      ? '  (inferred: ${c.why ?? ''})'
      : '';
  // Imports from outside the repository: one `outside:` line in `imports`.
  final outside = <String>{};
  const outsideKey = '\u0000outside';
  void addItem(Claim c, bool outgoing) {
    if (relation != null && c.r != relation) return;
    final other = outgoing ? c.o : c.s;
    if (outgoing &&
        c.r == 'imports' &&
        other.startsWith('?') &&
        c.why == 'outside the repository') {
      outside.add(other.substring(1));
      groups.putIfAbsent(('imports', 'imports'), () => {});
      return;
    }
    var names = _headings[c.r] ?? (c.r, '${c.r} (incoming)');
    if (!outgoing && c.r == 'imports') {
      final from = data.files[other];
      final path = data.files[id]?.path;
      if (from != null && from.parts.contains(path)) {
        names = (names.$1, 'part of the library');
      } else if (from != null && from.exports.contains(path)) {
        names = (names.$1, 'exported by');
      } else if (relation == null && users.contains(other)) {
        return;
      }
    }
    // A declaration's id already names its file: only the line is new. A
    // caller is shown at its call, not at the declaration holding it.
    final def = data.defs[other];
    final callLine =
        !outgoing &&
            const {'calls', 'uses_type', 'reads', 'names'}.contains(c.r)
        ? c.src.line
        : null;
    final place = callLine != null
        ? 'line $callLine'
        : def != null
        ? 'line ${def.line}'
        : _placeOf(data, other);
    // A card naming a file: the task's title is the claim's quote.
    final task = c.r == 'mentions' && c.by == 'human' && _codeId.hasMatch(c.o)
        ? c.src.quote
        : null;
    (groups[(c.r, outgoing ? names.$1 : names.$2)] ??= {}).putIfAbsent(
      other,
      () =>
          '- ${show(other)}${place == null ? '' : '  $place'}${marker(c, other)}'
          '${task == null ? '' : '  task: ${task.replaceAll('\n', ' ')}'}',
    );
  }

  for (final c in data.outgoing[id] ?? const <Claim>[]) {
    if (!ownMember(c)) addItem(c, true);
  }
  for (final c in data.incoming[id] ?? const <Claim>[]) {
    addItem(c, false);
  }
  if (relation == null || relation == 'used_by') {
    final ranked = <String, List<String>>{};
    for (final user in users) {
      (ranked[userKind(data.files[user]!.path)] ??= []).add(user);
    }
    for (final kind in const ['app', 'tools', 'tests']) {
      final of = ranked[kind];
      if (of == null) continue;
      groups[('used_by', 'used by $kind (${of.length})')] = {
        for (final user in of) user: '- ${show(user)}',
      };
    }
  }
  final order = ['used_by', ..._headings.keys];
  final keys = groups.keys.toList()
    ..sort((a, b) {
      int rank((String, String) k) {
        final i = order.indexOf(k.$1);
        return (i < 0 ? order.length : i) * 2 +
            (_headings[k.$1]?.$1 != k.$2 || k.$2.endsWith('(incoming)')
                ? 1
                : 0);
      }

      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.$1.compareTo(b.$1);
    });
  final items = {
    for (final k in keys)
      k:
          (groups[k]!.entries.toList()..sort((a, b) {
                final c = data.count(b.key).compareTo(data.count(a.key));
                return c != 0 ? c : a.key.compareTo(b.key);
              }))
              .toList(),
  };
  if (outside.isNotEmpty) {
    final names = outside.toList()..sort();
    items[('imports', 'imports')]!.add(
      MapEntry(
        outsideKey,
        'outside: ${names.take(8).join(', ')}'
        '${names.length > 8 ? ', +${names.length - 8}' : ''}',
      ),
    );
  }
  // The outside line stands for every outside import.
  int weight(MapEntry<String, String> e) =>
      e.key == outsideKey ? outside.length : 1;
  int left((String, String) k, int from) =>
      items[k]!.skip(from).fold(0, (n, e) => n + weight(e));

  // f. Budget: headings and "more" lines first, then items round-robin.
  String more((String, String) k, int left) =>
      '... $left more (ask with relation=${k.$1})';
  // Users that no single claim states: through a part or an export.
  final importers = {
    for (final c in around)
      if (c.r == 'imports') c.s,
  };
  final unclaimed = users.where((u) => !importers.contains(u)).length;
  String totals(int shown) =>
      '${around.length + unclaimed} claims around this node, $shown shown';
  var used = out.fold(0, (n, l) => n + l.length + 1) + totals(99999).length;
  final shown = {for (final k in keys) k: 0};
  final live = <(String, String)>[];
  for (final k in keys) {
    final cost = k.$2.length + 1 + more(k, left(k, 0)).length + 1;
    if (used + cost <= room) {
      used += cost;
      live.add(k);
    }
  }
  for (var progress = true; progress;) {
    progress = false;
    for (final k in live) {
      final n = items[k]!.length, s = shown[k]!;
      if (s >= n) continue;
      final delta =
          items[k]![s].value.length +
          1 +
          (s + 1 < n ? more(k, left(k, s + 1)).length + 1 : 0) -
          (more(k, left(k, s)).length + 1);
      if (used + delta <= room) {
        used += delta;
        shown[k] = s + 1;
        progress = true;
      }
    }
  }
  var total = 0;
  for (final k in live) {
    out.add(k.$2);
    final n = items[k]!.length, s = shown[k]!;
    total += items[k]!.take(s).fold(0, (t, e) => t + weight(e));
    out.addAll(items[k]!.take(s).map((e) => e.value));
    if (s < n) out.add(more(k, left(k, s)));
  }

  // depth 2: the most connected neighbours, one line each, while room is left.
  if (depth == 2) {
    final neighbours =
        {
          for (final k in keys)
            for (final e in items[k]!)
              if (!e.key.startsWith('?') && e.key != outsideKey) e.key,
        }.toList()..sort((a, b) {
          final c = data.count(b).compareTo(data.count(a));
          return c != 0 ? c : a.compareTo(b);
        });
    final lines = <String>[];
    for (final n in neighbours.take(5)) {
      final sizes = <String, int>{};
      for (final c in data.outgoing[n] ?? const <Claim>[]) {
        final h = (_headings[c.r] ?? (c.r, '')).$1;
        sizes[h] = (sizes[h] ?? 0) + 1;
      }
      for (final c in data.incoming[n] ?? const <Claim>[]) {
        final h = (_headings[c.r] ?? ('', '${c.r} (incoming)')).$2;
        sizes[h] = (sizes[h] ?? 0) + 1;
      }
      final top = sizes.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      lines.add(
        '- ${show(n)}: ${data.count(n)} claims; '
        '${top.take(3).map((e) => '${e.key} ${e.value}').join(', ')}',
      );
    }
    const title = 'One step further:';
    if (lines.isNotEmpty && used + title.length + 1 <= room) {
      final kept = <String>[];
      var extra = title.length + 1;
      for (final l in lines) {
        if (used + extra + l.length + 1 > room) break;
        extra += l.length + 1;
        kept.add(l);
      }
      if (kept.isNotEmpty) {
        used += extra;
        out
          ..add(title)
          ..addAll(kept);
      }
    }
  }
  out.add(totals(total));
  return out.join('\n');
}

final _repoPrefix = RegExp(r'^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+):');

/// When every code id in [ids] is inside one repository: the line saying so
/// and a function that drops `owner/name:` from those ids. Note ids and
/// other ids stay whole.
(String?, String Function(String)) _shortIds(Iterable<String> ids) {
  final repos = {
    for (final id in ids)
      if (_repoPrefix.firstMatch(id) case final m?) m[1]!,
  };
  if (repos.length != 1) return (null, (id) => id);
  final prefix = '${repos.single}:';
  return (
    'Ids below are inside ${repos.single}:',
    (id) => id.startsWith(prefix) ? id.substring(prefix.length) : id,
  );
}

/// The ids [what] names. `guess`: no node has that name, these contain it.
(List<String>, {bool guess}) _resolve(ExploreData data, String what) {
  final exact = _named(data, what);
  if (exact.isNotEmpty) return (exact, guess: false);
  final words = what
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty);
  if (words.isEmpty) return (const [], guess: false);
  bool hit(String text) => words.every(text.toLowerCase().contains);
  // Several words are a search, not a name.
  return (
    {
      for (final e in data.notes.entries)
        if (hit(e.value.title)) e.key,
      for (final id in data.defs.keys)
        if (hit(id.substring(id.lastIndexOf('#') + 1))) id,
      for (final e in data.files.entries)
        if (hit(e.value.path)) e.key,
    }.toList(),
    guess: words.length == 1,
  );
}

List<String> _named(ExploreData data, String what) {
  final lower = what.toLowerCase();
  final mapRepo = {
    for (final m in data.maps.values) m.repo.toLowerCase(): m.repo,
  };
  if (data.notes.containsKey(what) ||
      data.outgoing.containsKey(what) ||
      data.incoming.containsKey(what) ||
      data.files.containsKey(what) ||
      data.defs.containsKey(what)) {
    return [what];
  }
  if (mapRepo[lower] case final repo?) return [repo];
  // A path or `path#decl` without `owner/name:`, in the saved maps.
  final inMaps = [
    for (final m in data.maps.values)
      if (data.files.containsKey('${m.repo}:$what') ||
          data.defs.containsKey('${m.repo}:$what'))
        '${m.repo}:$what',
  ];
  if (inMaps.isNotEmpty) return inMaps;
  // A file that task cards name in a repository with no saved map.
  final named = [
    for (final id in data.incoming.keys)
      if (_codeId.hasMatch(id) && id.endsWith(':$what')) id,
  ];
  if (named.isNotEmpty) return named;
  final titled = {
    for (final e in data.notes.entries)
      if (e.value.title.toLowerCase() == lower ||
          e.value.aliases.any((a) => a.toLowerCase() == lower))
        e.key,
  };
  if (titled.isNotEmpty) return titled.toList();
  final code = {
    for (final id in data.defs.keys)
      if (id.substring(id.lastIndexOf('#') + 1) == what) id,
    for (final e in data.files.entries)
      if (e.value.path == what || e.value.path.split('/').last == what) e.key,
  };
  if (code.isNotEmpty) return code.toList();
  // A member by its own name: `save` for `Store.save`.
  return [
    for (final id in data.defs.keys)
      if (id.endsWith('.$what') && id.contains('#')) id,
  ];
}

List<String> _nearest(ExploreData data, String what) {
  final names = <String>{
    for (final n in data.notes.values) ...[n.title, if (n.id.isNotEmpty) n.id],
    for (final id in data.defs.keys) id.substring(id.lastIndexOf('#') + 1),
  };
  final target = what.toLowerCase();
  final scored =
      [for (final n in names) (n, _distance(target, n.toLowerCase()))]
        ..sort((a, b) {
          final c = a.$2.compareTo(b.$2);
          return c != 0 ? c : a.$1.compareTo(b.$1);
        });
  return [for (final s in scored.take(3)) s.$1];
}

int _distance(String a, String b) {
  var previous = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final current = [i, ...List.filled(b.length, 0)];
    for (var j = 1; j <= b.length; j++) {
      current[j] = math.min(
        math.min(current[j - 1] + 1, previous[j] + 1),
        previous[j - 1] + (a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1),
      );
    }
    previous = current;
  }
  return previous[b.length];
}

/// When no name matches (GF.7b): up to 5 declarations, files and notes whose
/// name, path or title share the most words with [query], each with the
/// words it shares. Word matches, not graph facts.
List<(String, List<String>)> _wordMatches(ExploreData data, String query) {
  final want = plainWords(query);
  if (want.isEmpty) return const [];
  final scored = <(String, List<String>, int)>[];
  void consider(String id, String text, int weight) {
    final have = plainWords(text);
    final shared = [
      for (final w in want)
        if (have.contains(w)) w,
    ];
    if (shared.isNotEmpty) {
      scored.add((id, shared, shared.length * 4 + weight));
    }
  }

  for (final e in data.notes.entries) {
    consider(e.key, [e.value.title, ...e.value.aliases].join(' '), 2);
  }
  for (final e in data.files.entries) {
    consider(e.key, e.value.path, 1);
  }
  for (final id in data.defs.keys) {
    consider(id, id.substring(id.lastIndexOf('#') + 1), 0);
  }
  scored.sort((a, b) {
    final c = b.$3.compareTo(a.$3);
    if (c != 0) return c;
    final l = a.$1.length.compareTo(b.$1.length);
    return l != 0 ? l : a.$1.compareTo(b.$1);
  });
  return [for (final s in scored.take(5)) (s.$1, s.$2)];
}

/// The node ids [what] names, as explore resolves them (GF.6 exports).
List<String> exploreMatches(ExploreData data, String what) =>
    _resolve(data, what.trim()).$1;
