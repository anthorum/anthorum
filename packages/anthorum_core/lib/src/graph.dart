import 'dart:math' as math;

import 'models.dart';
import 'scanner.dart' show normalizeTag;
import 'knowledge.dart';
import 'origin.dart';
import 'graph_claims.dart' show Claim;
import 'graph_note_claims.dart' show noteClaims;
import 'repo_map.dart' show repoOfProperties;

/// Append only: edges sort by `kind.index`.
/// `added` joins a day to a note created then (Timeline); `cooccurs` joins two
/// topics that share notes (Overview).
enum GraphEdgeKind {
  link,
  citation,
  tag,
  read,
  finished,
  added,
  cooccurs,
  partOf,
}

/// A tag on fewer notes than this is a pure leaf (a hub node wired to a single
/// note connects nothing), so it is not promoted to a concept node in the note
/// graph. Real vaults carry thousands of one-off tags; dropping the leaves keeps
/// the graph about connections without losing any actual connectivity.
const kConceptMinNotes = 2;

/// Threshold for the aggregated concept-map overview — higher than
/// [kConceptMinNotes] so the map shows only substantial topics, not every pair.
const kConceptMapMinNotes = 5;

/// Least cosine (`shared / sqrt(notesA * notesB)`) for two tags to count as
/// linked when grouping topics; see [computeCommunities].
///
/// 0.2 on a real 13k-note vault (834 tags): tags that share three notes with
/// a big tag by chance (`unsloth`, `ошибка` with `open-source`, cosine under
/// 0.1) stay apart, tags that really go together (`chat`, `thesis`,
/// `worklog`, 0.93) stay together. Changing it changes [kClusterGrouping].
const kCommunityMinCosine = 0.2;

/// What a node represents. Notes are documents; concepts are tags promoted to
/// hubs; works are cited bibliographic entries. Concept/work nodes turn a tag
/// or citekey shared by k notes into a single k-spoke star instead of a
/// k*(k-1)/2 note-to-note edge cloud.
enum GraphNodeKind { note, concept, work, day }

class GraphNode {
  const GraphNode({
    required this.path,
    required this.title,
    this.kind = GraphNodeKind.note,
    this.noteKind = '',
    this.origin = NoteOrigin.typed,
    this.problemCount = 0,
    this.count = 0,
    this.modifiedMillis,
  });

  final String path;
  final String title;
  final GraphNodeKind kind;

  /// The note's kind (`article`, `audio`, ...); empty for hubs and days.
  final String noteKind;

  /// Where the note came from; [NoteOrigin.typed] for hubs and days.
  final NoteOrigin origin;
  final int problemCount;

  /// For concept/work hubs: how many notes carry this tag/citekey (drives the
  /// count badge and the concept-map overview). 0 for note nodes.
  final int count;

  /// Last edit of the note, milliseconds since the epoch (the index's
  /// `NoteRef.modifiedMillis`); null for hubs, days and notes without one.
  final int? modifiedMillis;
}

class GraphEdge {
  const GraphEdge({
    required this.from,
    required this.to,
    this.kind = GraphEdgeKind.link,
    this.weight = 1,
    this.status = KnowledgeStatus.accepted,
    this.mutual = false,
  });

  final String from;
  final String to;
  final GraphEdgeKind kind;
  final int weight;
  final KnowledgeStatus status;

  /// A link that also exists from [to] to [from]; drawn and counted once.
  final bool mutual;
}

class NoteGraph {
  const NoteGraph({required this.nodes, required this.edges});

  final List<GraphNode> nodes;
  final List<GraphEdge> edges;
}

/// The relations [NoteLinks] reads.
const graphRelations = {'links_to', 'cites', 'about'};

/// The resolved links, citations and repositories of the notes of [index],
/// all made from note claims: by default the index's backlinks, which the
/// indexer makes from the notes' `links_to` claims (graph format GF.3c), so
/// reading them resolves nothing again; or the given [claims] ([noteClaims],
/// [allClaims]), of which only notes of [index] are kept. A target not found
/// (`?name`) or matching several notes (`ambiguous`) is no link (the review
/// screen is GF.6); a note's link to itself is left out.
class NoteLinks {
  NoteLinks._(this.outgoing, this.backlinks, this.citations, this.repos);

  factory NoteLinks(VaultIndex index, {List<Claim>? claims}) {
    final outgoing = <String, Set<String>>{};
    final citations = <String, List<String>>{};
    final repos = <String, String>{};
    if (claims == null) {
      index.backlinksByTarget.forEach((to, sources) {
        if (!index.notesByPath.containsKey(to)) return;
        for (final from in sources) {
          if (from != to && index.notesByPath.containsKey(from)) {
            (outgoing[from] ??= {}).add(to);
          }
        }
      });
      for (final note in index.notes) {
        if (note.citations.isNotEmpty) {
          citations[note.path] = note.citations.toSet().toList();
        }
        if (repoOfProperties(note.properties) case final repo?) {
          repos[note.path] = repo.slug;
        }
      }
    } else {
      // A claim names a note by id: an id two notes share cannot say which,
      // so their claims are left out rather than given to the wrong note
      // (`vault-health` lists shared ids).
      final pathOf = <String, String?>{};
      for (final note in index.notes) {
        final id = note.id.isEmpty ? note.path : note.id;
        pathOf[id] = pathOf.containsKey(id) ? null : note.path;
      }
      for (final claim in claims) {
        if (claim.sure != 'extracted') continue;
        final from = pathOf[claim.s];
        if (from == null) continue;
        switch (claim.r) {
          case 'links_to':
            final to = pathOf[claim.o];
            if (to != null && to != from) (outgoing[from] ??= {}).add(to);
          case 'cites' when claim.o.startsWith('cite:'):
            (citations[from] ??= []).add(claim.o.substring(5));
          case 'about':
            repos[from] = claim.o;
        }
      }
    }
    final backlinks = <String, List<String>>{};
    for (final entry in outgoing.entries) {
      for (final to in entry.value) {
        (backlinks[to] ??= []).add(entry.key);
      }
    }
    for (final list in backlinks.values) {
      list.sort();
    }
    return NoteLinks._(outgoing, backlinks, citations, repos);
  }

  /// Note path to the paths it links to.
  final Map<String, Set<String>> outgoing;

  /// Note path to the paths linking to it, sorted.
  final Map<String, List<String>> backlinks;

  /// Note path to its citation keys.
  final Map<String, List<String>> citations;

  /// Note path to the repository (`owner/name`) it is about.
  final Map<String, String> repos;

  /// Whether [from] links to [to].
  bool links(String from, String to) => outgoing[from]?.contains(to) ?? false;
}

NoteGraph buildNoteGraph(VaultIndex index, {List<Claim>? claims}) {
  final links = NoteLinks(index, claims: claims);
  final problemCounts = <String, int>{};
  for (final problem in index.problems) {
    problemCounts.update(
      problem.subject,
      (value) => value + 1,
      ifAbsent: () => 1,
    );
  }
  final nodes = <GraphNode>[
    for (final note in index.notes)
      GraphNode(
        path: note.path,
        title: note.title,
        noteKind: note.kind,
        origin: originOf(note),
        problemCount: problemCounts[note.path] ?? 0,
        modifiedMillis: note.modifiedMillis,
      ),
  ];

  final edges = <GraphEdge>[
    for (final entry in links.outgoing.entries)
      for (final target in entry.value)
        if (!links.links(target, entry.key))
          GraphEdge(from: entry.key, to: target)
        else if (entry.key.compareTo(target) < 0)
          GraphEdge(from: entry.key, to: target, mutual: true),
  ];
  // Tags and citations become their own hub nodes with note->entity spokes,
  // rather than fanning every co-occurring pair of notes into a clique. Single-
  // note tags are dropped (leaf hubs that connect nothing), and so are tags
  // that name no topic (`journal`, a number) or only repeat a page's kind:
  // `person` would join everybody in a contact book to one hub.
  final kindTags = _kindTags(index);
  _addEntityNodes(
    index.notes,
    (note) => note.tags.where((tag) => _isTopicTag(tag, kindTags)),
    GraphNodeKind.concept,
    'concept',
    GraphEdgeKind.tag,
    nodes,
    edges,
    minNotes: kConceptMinNotes,
  );
  // A cited paper with a page of its own is that page, not a second dot.
  final paperPages = <String, String>{
    for (final note in index.notes)
      if (note.properties['citekey'] case final String key when key.isNotEmpty)
        key: note.path,
  };
  links.citations.forEach((from, keys) {
    for (final to in {for (final key in keys) ?paperPages[key]}) {
      if (to == from || links.links(from, to) || links.links(to, from)) {
        continue;
      }
      edges.add(GraphEdge(from: from, to: to, kind: GraphEdgeKind.citation));
    }
  });
  _addEntityNodes(
    index.notes,
    (note) => (links.citations[note.path] ?? const <String>[]).where(
      (key) => !paperPages.containsKey(key),
    ),
    GraphNodeKind.work,
    'cite',
    GraphEdgeKind.citation,
    nodes,
    edges,
  );
  _addRepoNodes(index.notes, links, nodes, edges);
  edges.sort((a, b) {
    final byFrom = a.from.compareTo(b.from);
    if (byFrom != 0) return byFrom;
    final byTo = a.to.compareTo(b.to);
    if (byTo != 0) return byTo;
    return a.kind.index.compareTo(b.kind.index);
  });
  return NoteGraph(nodes: nodes, edges: edges);
}

/// Node id prefix of a GitHub repository in the note graph (`repo:owner/name`).
const repoNodePrefix = 'repo:';

/// One hub per GitHub repository the vault works with, linked from the notes
/// about it: a repository a note names in its `github` property (a project,
/// an app), or one that two or more clipped pages come from. A single
/// clipped page of a repository adds no hub (hundreds of one-off articles
/// would bury the graph).
void _addRepoNodes(
  Iterable<NoteRef> notes,
  NoteLinks links,
  List<GraphNode> nodes,
  List<GraphEdge> edges,
) {
  final notesByRepo = <String, List<String>>{};
  final declared = <String>{};
  for (final note in notes) {
    final slug = links.repos[note.path];
    if (slug == null) continue;
    (notesByRepo[slug] ??= []).add(note.path);
    if (note.properties['github'] is String) declared.add(slug);
  }
  for (final slug in notesByRepo.keys.toList()..sort()) {
    final paths = notesByRepo[slug]!..sort();
    if (paths.length < 2 && !declared.contains(slug)) continue;
    nodes.add(
      GraphNode(
        path: '$repoNodePrefix$slug',
        title: slug,
        kind: GraphNodeKind.work,
        count: paths.length,
      ),
    );
    for (final path in paths) {
      edges.add(
        GraphEdge(
          from: path,
          to: '$repoNodePrefix$slug',
          kind: GraphEdgeKind.citation,
        ),
      );
    }
  }
}

/// Notes that take part in a part_of relation, joined by `partOf` edges drawn child to parent.
NoteGraph buildStructureGraph(VaultIndex index) {
  final notesById = {for (final note in index.notes) note.id: note};
  final pairs = <(String, String)>{};
  for (final entry in childrenByParent(index.notes).entries) {
    final parent = notesById[entry.key]!;
    for (final child in entry.value) {
      if (child.path != parent.path) pairs.add((child.path, parent.path));
    }
  }
  final paths = <String>{
    for (final (child, parent) in pairs) ...[child, parent],
  };
  final problemCounts = <String, int>{};
  for (final problem in index.problems) {
    problemCounts.update(
      problem.subject,
      (value) => value + 1,
      ifAbsent: () => 1,
    );
  }
  final nodes = <GraphNode>[
    for (final note in index.notesByPath.values)
      if (paths.contains(note.path))
        GraphNode(
          path: note.path,
          title: note.title,
          noteKind: note.kind,
          origin: originOf(note),
          problemCount: problemCounts[note.path] ?? 0,
          modifiedMillis: note.modifiedMillis,
        ),
  ];
  final edges =
      <GraphEdge>[
        for (final (child, parent) in pairs)
          GraphEdge(from: child, to: parent, kind: GraphEdgeKind.partOf),
      ]..sort((a, b) {
        final byFrom = a.from.compareTo(b.from);
        return byFrom != 0 ? byFrom : a.to.compareTo(b.to);
      });
  return NoteGraph(nodes: nodes, edges: edges);
}

/// Adds one hub node per distinct key returned by [keyOf] (a tag or citekey)
/// plus a note->hub edge per note carrying it. A key on k notes yields k edges,
/// not k*(k-1)/2. Hub node path is `<idPrefix>:<key>`; appended deterministically
/// (keys sorted) after the note nodes so ordering stays stable.
void _addEntityNodes(
  Iterable<NoteRef> notes,
  Iterable<String> Function(NoteRef note) keyOf,
  GraphNodeKind nodeKind,
  String idPrefix,
  GraphEdgeKind edgeKind,
  List<GraphNode> nodes,
  List<GraphEdge> edges, {
  int minNotes = 1,
}) {
  final notesByKey = <String, Set<String>>{};
  for (final note in notes) {
    for (final key in keyOf(note)) {
      notesByKey.putIfAbsent(key, () => {}).add(note.path);
    }
  }
  for (final key in notesByKey.keys.toList()..sort()) {
    final notePaths = notesByKey[key]!;
    if (notePaths.length < minNotes) continue;
    nodes.add(
      GraphNode(
        path: '$idPrefix:$key',
        title: key,
        kind: nodeKind,
        count: notePaths.length,
      ),
    );
    for (final notePath in notePaths.toList()..sort()) {
      edges.add(
        GraphEdge(from: notePath, to: '$idPrefix:$key', kind: edgeKind),
      );
    }
  }
}

/// Aggregated concept-map overview: nodes are substantial concepts (tags on
/// >= [minNotes] notes) badged by article count; edges connect concepts that
/// co-occur on >= [minCoOccur] notes. Articles are not shown — the UI expands a
/// concept into its notes via [buildLocalNoteGraph] rooted at `concept:<tag>`.
/// At ~hundreds of concepts the O(concepts^2) co-occurrence pass is cheap.
/// ponytail: O(concepts^2); revisit only if the promoted-concept count explodes.
NoteGraph buildConceptMap(
  VaultIndex index, {
  int minNotes = kConceptMapMinNotes,
  int minCoOccur = 3,
}) {
  final notesByTag = tagToNotes(index);
  final promoted = {
    for (final entry in notesByTag.entries)
      if (entry.value.length >= minNotes) entry.key: entry.value,
  };
  final keys = promoted.keys.toList()..sort();
  final nodes = [
    for (final key in keys)
      GraphNode(
        path: 'concept:$key',
        title: key,
        kind: GraphNodeKind.concept,
        count: promoted[key]!.length,
      ),
  ];
  final edges = <GraphEdge>[];
  for (var i = 0; i < keys.length; i++) {
    for (var j = i + 1; j < keys.length; j++) {
      final shared = promoted[keys[i]]!.intersection(promoted[keys[j]]!).length;
      if (shared >= minCoOccur) {
        edges.add(
          GraphEdge(
            from: 'concept:${keys[i]}',
            to: 'concept:${keys[j]}',
            kind: GraphEdgeKind.cooccurs,
            weight: shared,
          ),
        );
      }
    }
  }
  return NoteGraph(nodes: nodes, edges: edges);
}

/// Structural tags that sit on many notes but say nothing about topic
/// ('journal' on every daily, 'inbox' as a holding pen, plus any digit-only
/// tag like a bare year '2025'): excluded alongside kind aliases so they can't
/// become the highest-degree hub in every graph mode.
final _structuralTags = {'journal', 'daily', 'inbox'};
final _digitOnlyTagPattern = RegExp(r'^\d+$');

/// Tags that only repeat what a page is (`person`, `article`).
Set<String> _kindTags(VaultIndex index) => {
  for (final note in index.notesByPath.values)
    if (note.kind != 'note') normalizeTag(note.kind),
};

bool _isTopicTag(String tag, Set<String> kindTags) =>
    !kindTags.contains(tag) &&
    !_structuralTags.contains(tag) &&
    !_digitOnlyTagPattern.hasMatch(tag);

/// Maps each tag to the set of note paths carrying it — one cheap pass, shared
/// by the concept map and community detection.
/// ponytail: plain helper, not a memoized field — `VaultIndex` is a const model
/// and this runs once per graph rebuild, not in a hot loop.
Map<String, Set<String>> tagToNotes(VaultIndex index) {
  // Kind-alias tags (kind `article` → tag `article`, see the scanner) are
  // filter chips, not concepts: on a real vault `article` sits on thousands
  // of notes and would be the highest-degree hub in every graph mode and
  // swallow community detection. Excluded here so the concept map, Louvain
  // communities, and the Voronoi treemap all skip them in one place. Structural
  // tags ('journal' on every daily, 'inbox', digit-only years) are likewise
  // skipped: on a real vault they sit on many notes but say nothing about topic.
  final kindTags = _kindTags(index);
  final byTag = <String, Set<String>>{};
  for (final note in index.notesByPath.values) {
    for (final tag in note.tags) {
      if (!_isTopicTag(tag, kindTags)) continue;
      byTag.putIfAbsent(tag, () => {}).add(note.path);
    }
  }
  return byTag;
}

/// A `note -> community` assignment plus the tag grouping behind it. `clusterOrder`
/// is a stable label order (biggest community first) so callers can index a color
/// or a seed position off it deterministically.
class CommunityMap {
  const CommunityMap({
    required this.tagToCluster,
    required this.noteToCluster,
    required this.clusterOrder,
  });

  /// Promoted tag -> its community label (the community's human-readable name).
  final Map<String, String> tagToCluster;

  /// Note path -> its community label. Notes with no promoted tag are absent.
  final Map<String, String> noteToCluster;

  /// Distinct community labels, largest (by note count) first — the index a
  /// caller uses for a per-community color/seed.
  final List<String> clusterOrder;
}

/// Groups tags into communities by **label propagation** over the tag
/// co-occurrence graph (only tags on >= [minNotes] notes participate; an edge
/// exists when two tags share >= [minCoOccur] notes **and** the share is a real
/// part of both tags: cosine `shared / sqrt(notesA * notesB)` >= [minCosine].
/// Without the cosine floor a big tag (`open-source` on hundreds of clipped
/// READMEs) linked to every small tag it met three times, and label
/// propagation chained unrelated topics through it).
/// Each note is then assigned the community of its dominant tag — the promoted
/// tag it carries that spans the most notes. Deterministic (sorted iteration,
/// lexicographic tie-breaks) so it is safe to run in a background isolate.
/// ponytail: label propagation; swap for Louvain only if communities come out too coarse.
CommunityMap computeCommunities(
  VaultIndex index, {
  int minNotes = kConceptMapMinNotes,
  int minCoOccur = 3,
  double minCosine = kCommunityMinCosine,
}) {
  final byTag = tagToNotes(index);
  final promoted = {
    for (final e in byTag.entries)
      if (e.value.length >= minNotes) e.key: e.value,
  };
  final tags = promoted.keys.toList()..sort();

  // Weighted adjacency: tag -> {neighbor: sharedNoteCount}.
  final adj = {for (final t in tags) t: <String, int>{}};
  for (var i = 0; i < tags.length; i++) {
    for (var j = i + 1; j < tags.length; j++) {
      final a = promoted[tags[i]]!, b = promoted[tags[j]]!;
      final shared = a.intersection(b).length;
      if (shared >= minCoOccur &&
          shared >= minCosine * math.sqrt(a.length * b.length)) {
        adj[tags[i]]![tags[j]] = shared;
        adj[tags[j]]![tags[i]] = shared;
      }
    }
  }

  // Seed each tag with its own label; each pass a tag adopts the neighbor label
  // carrying the greatest incident weight (ties -> lexicographically smallest).
  final label = {for (final t in tags) t: t};
  for (var pass = 0; pass < 10; pass++) {
    var changed = false;
    for (final t in tags) {
      final neighbors = adj[t]!;
      if (neighbors.isEmpty) continue;
      final weightByLabel = <String, int>{};
      neighbors.forEach((n, w) {
        weightByLabel.update(label[n]!, (v) => v + w, ifAbsent: () => w);
      });
      var best = label[t]!;
      var bestW = weightByLabel[best] ?? 0;
      weightByLabel.forEach((lbl, w) {
        if (w > bestW || (w == bestW && lbl.compareTo(best) < 0)) {
          best = lbl;
          bestW = w;
        }
      });
      if (best != label[t]) {
        label[t] = best;
        changed = true;
      }
    }
    if (!changed) break;
  }

  // Group tags by their final label, then name each community by its
  // highest-note-count member (tie -> smallest tag).
  final members = <String, List<String>>{};
  for (final t in tags) {
    members.putIfAbsent(label[t]!, () => []).add(t);
  }
  final tagToCluster = <String, String>{};
  for (final group in members.values) {
    group.sort((a, b) {
      final byCount = promoted[b]!.length.compareTo(promoted[a]!.length);
      return byCount != 0 ? byCount : a.compareTo(b);
    });
    final name = group.first;
    for (final t in group) {
      tagToCluster[t] = name;
    }
  }

  return _communitiesForTagMap(index, tagToCluster, promoted);
}

/// Builds a community map from a persisted tag-to-cluster snapshot.
CommunityMap communitiesFromSnapshot(
  VaultIndex index,
  Map<String, List<String>> clusters,
) {
  final tagToCluster = <String, String>{};
  for (final entry in clusters.entries) {
    for (final tag in entry.value) {
      tagToCluster[tag] = entry.key;
    }
  }
  final byTag = tagToNotes(index);
  final promoted = {
    for (final tag in tagToCluster.keys)
      if (byTag.containsKey(tag)) tag: byTag[tag]!,
  };
  return _communitiesForTagMap(index, tagToCluster, promoted);
}

CommunityMap _communitiesForTagMap(
  VaultIndex index,
  Map<String, String> tagToCluster,
  Map<String, Set<String>> promoted,
) {
  // Each note -> community of its dominant promoted tag (most notes; tie ->
  // smallest tag). Notes with no promoted tag stay unassigned.
  final noteToCluster = <String, String>{};
  for (final note in index.notesByPath.values) {
    String? bestTag;
    var bestCount = -1;
    for (final tag in note.tags) {
      final count = promoted[tag]?.length;
      if (count == null) continue;
      if (count > bestCount ||
          (count == bestCount &&
              (bestTag == null || tag.compareTo(bestTag) < 0))) {
        bestTag = tag;
        bestCount = count;
      }
    }
    if (bestTag != null) noteToCluster[note.path] = tagToCluster[bestTag]!;
  }

  // Stable order: biggest community (by note count) first, then by name.
  final sizeByCluster = <String, int>{};
  noteToCluster.forEach(
    (_, c) => sizeByCluster.update(c, (v) => v + 1, ifAbsent: () => 1),
  );
  final clusterOrder = sizeByCluster.keys.toList()
    ..sort((a, b) {
      final bySize = sizeByCluster[b]!.compareTo(sizeByCluster[a]!);
      return bySize != 0 ? bySize : a.compareTo(b);
    });

  return CommunityMap(
    tagToCluster: tagToCluster,
    noteToCluster: noteToCluster,
    clusterOrder: clusterOrder,
  );
}

final _isoDayPattern = RegExp(r'^\d{4}-\d{2}-\d{2}');

/// A time-perspective projection of notes the user touched: any non-daily note
/// with an entry in [readDayByPath] or a `finished` property matching
/// `YYYY-MM-DD`. Such notes can have `added`, `read`, and `finished` edges for
/// their added, opened, and finished days respectively. Bounded to the most
/// recent [windowDays] days represented by those edges.
NoteGraph buildTimelineGraph(
  VaultIndex index,
  Map<String, String> readDayByPath, {
  int windowDays = 45,
}) {
  String? addedDay(NoteRef note) {
    final date = note.date;
    if (date != null && _isoDayPattern.hasMatch(date)) {
      return date.substring(0, 10);
    }
    final millis = note.modifiedMillis;
    if (millis != null) {
      return DateTime.fromMillisecondsSinceEpoch(
        millis,
      ).toIso8601String().split('T').first;
    }
    return null;
  }

  final candidateEdges = <String, List<GraphEdge>>{};
  for (final note in index.notes.where((note) => note.kind != 'daily')) {
    final added = addedDay(note);
    final read = readDayByPath[note.path];
    final finishedValue = note.properties['finished'];
    final finished =
        finishedValue is String &&
            RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(finishedValue)
        ? finishedValue
        : null;
    // Opening counts only for articles; anything else needs a finished day.
    if (finished == null && (read == null || note.kind != 'article')) continue;
    candidateEdges[note.path] = [
      if (added != null)
        GraphEdge(from: 'day:$added', to: note.path, kind: GraphEdgeKind.added),
      if (read != null)
        GraphEdge(from: 'day:$read', to: note.path, kind: GraphEdgeKind.read),
      if (finished != null)
        GraphEdge(
          from: 'day:$finished',
          to: note.path,
          kind: GraphEdgeKind.finished,
        ),
    ];
  }
  final allDays = {
    for (final edges in candidateEdges.values)
      for (final edge in edges) edge.from.substring(4),
  }.toList()..sort();
  final window = allDays.length <= windowDays
      ? allDays.toSet()
      : allDays.sublist(allDays.length - windowDays).toSet();

  final edges = <GraphEdge>[];
  final usedNotes = <String, NoteRef>{};
  for (final note in index.notes.where(
    (note) => candidateEdges.containsKey(note.path),
  )) {
    final noteEdges = candidateEdges[note.path]!
        .where((edge) => window.contains(edge.from.substring(4)))
        .toList();
    if (noteEdges.isEmpty) continue;
    usedNotes[note.path] = note;
    edges.addAll(noteEdges);
  }
  // A page is listed once, under its newest day: that is what a day counts.
  final newestDay = timelineNewestDays(edges);
  final dayCounts = <String, int>{
    for (final edge in edges) edge.from.substring(4): 0,
  };
  for (final day in newestDay.values) {
    dayCounts.update(day.substring(4), (count) => count + 1);
  }
  final nodes = <GraphNode>[
    for (final day in dayCounts.keys.toList()..sort())
      GraphNode(
        path: 'day:$day',
        title: day,
        kind: GraphNodeKind.day,
        count: dayCounts[day]!,
      ),
    for (final note
        in usedNotes.values.toList()..sort((a, b) => a.path.compareTo(b.path)))
      GraphNode(
        path: note.path,
        title: note.title,
        noteKind: note.kind,
        origin: originOf(note),
        modifiedMillis: note.modifiedMillis,
      ),
  ];
  edges.sort((a, b) {
    final byFrom = a.from.compareTo(b.from);
    if (byFrom != 0) return byFrom;
    final byTo = a.to.compareTo(b.to);
    return byTo != 0 ? byTo : a.kind.index.compareTo(b.kind.index);
  });
  return NoteGraph(nodes: nodes, edges: edges);
}

/// The newest `day:` node each page of a timeline is joined to.
Map<String, String> timelineNewestDays(Iterable<GraphEdge> edges) {
  final newest = <String, String>{};
  for (final e in edges) {
    if (!e.from.startsWith('day:')) continue;
    final current = newest[e.to];
    if (current == null || e.from.compareTo(current) > 0) {
      newest[e.to] = e.from;
    }
  }
  return newest;
}

NoteGraph buildLocalNoteGraph(
  VaultIndex index,
  String? currentPath, {
  int hops = 2,
  int limit = 100,
  int hubFanout = 12,
  List<(String from, String to)> pending = const [],
  List<Claim>? claims,
}) {
  if (currentPath == null) {
    return const NoteGraph(nodes: [], edges: []);
  }
  final full = buildNoteGraph(index, claims: claims);
  // A busy hub (#journal on every daily) reached past the root is shown but
  // not expanded, otherwise one shared tag pulls the whole vault in.
  final degree = <String, int>{};
  for (final edge in full.edges) {
    degree[edge.from] = (degree[edge.from] ?? 0) + 1;
    degree[edge.to] = (degree[edge.to] ?? 0) + 1;
  }
  final selected = <String>{currentPath};
  var frontier = <String>{currentPath};
  for (var hop = 0; hop < hops && selected.length < limit; hop++) {
    if (hop > 0) {
      frontier = {
        for (final path in frontier)
          if ((degree[path] ?? 0) <= hubFanout) path,
      };
    }
    final next = <String>{};
    for (final edge in full.edges) {
      if (frontier.contains(edge.from)) next.add(edge.to);
      if (frontier.contains(edge.to)) next.add(edge.from);
    }
    next.removeAll(selected);
    for (final path in next.toList()..sort()) {
      if (selected.length == limit) break;
      selected.add(path);
    }
    frontier = next;
  }
  for (final (from, to) in pending) {
    if (!selected.contains(from) ||
        !full.nodes.any((node) => node.path == to)) {
      continue;
    }
    if (!selected.contains(to) && selected.length < limit) selected.add(to);
  }
  final local = restrictNoteGraph(full, selected);
  final edges = [...local.edges];
  for (final (from, to) in pending) {
    if (!selected.contains(from) ||
        !selected.contains(to) ||
        local.edges.any(
          (edge) =>
              (edge.from == from && edge.to == to ||
                  edge.mutual && edge.from == to && edge.to == from) &&
              edge.status == KnowledgeStatus.accepted,
        )) {
      continue;
    }
    edges.add(GraphEdge(from: from, to: to, status: KnowledgeStatus.proposed));
  }
  return NoteGraph(nodes: local.nodes, edges: edges);
}

/// Restricts [graph] to just the nodes in [paths] (and edges between them).
NoteGraph restrictNoteGraph(NoteGraph graph, Set<String> paths) => NoteGraph(
  nodes: graph.nodes.where((node) => paths.contains(node.path)).toList(),
  edges: graph.edges
      .where((edge) => paths.contains(edge.from) && paths.contains(edge.to))
      .toList(),
);

class GraphStats {
  const GraphStats({required this.orphanPaths});

  final List<String> orphanPaths;
}

/// Cheap degree-count diagnostics: notes with no edges at all ([orphanPaths],
/// sorted).
GraphStats computeGraphStats(NoteGraph graph) {
  final degree = {for (final node in graph.nodes) node.path: 0};
  for (final edge in graph.edges) {
    degree[edge.from] = (degree[edge.from] ?? 0) + 1;
    degree[edge.to] = (degree[edge.to] ?? 0) + 1;
  }
  final orphans =
      degree.entries
          .where((entry) => entry.value == 0)
          .map((entry) => entry.key)
          .toList()
        ..sort();
  return GraphStats(orphanPaths: orphans);
}

/// The [maxNotes] best-connected notes of [buildNoteGraph], plus the hubs that join at least two of them (at most maxNotes ~/ 4).
NoteGraph buildNetworkGraph(
  VaultIndex index, {
  int maxNotes = 160,
  List<Claim>? claims,
}) {
  final graph = buildNoteGraph(index, claims: claims);
  final notes = graph.nodes
      .where((node) => node.kind == GraphNodeKind.note)
      .toList();
  final scores = {for (final note in notes) note.path: 0};
  for (final edge in graph.edges) {
    if (scores.containsKey(edge.from)) {
      scores[edge.from] = scores[edge.from]! + 1;
    }
    if (scores.containsKey(edge.to)) scores[edge.to] = scores[edge.to]! + 1;
  }
  // shortcut: sorts all notes and hubs; use bounded selection if graphs grow large.
  notes.sort((a, b) {
    final byScore = scores[b.path]!.compareTo(scores[a.path]!);
    return byScore != 0 ? byScore : a.path.compareTo(b.path);
  });
  final kept = notes
      .take(maxNotes < 0 ? 0 : maxNotes)
      .map((n) => n.path)
      .toSet();
  final hubNotes = <String, Set<String>>{};
  final hubs = graph.nodes
      .where(
        (node) =>
            node.kind == GraphNodeKind.concept ||
            node.kind == GraphNodeKind.work,
      )
      .toList();
  final hubPaths = hubs.map((node) => node.path).toSet();
  for (final edge in graph.edges) {
    if (kept.contains(edge.from) && hubPaths.contains(edge.to)) {
      hubNotes.putIfAbsent(edge.to, () => {}).add(edge.from);
    }
    if (kept.contains(edge.to) && hubPaths.contains(edge.from)) {
      hubNotes.putIfAbsent(edge.from, () => {}).add(edge.to);
    }
  }
  hubs.removeWhere((hub) => (hubNotes[hub.path]?.length ?? 0) < 2);
  hubs.sort((a, b) {
    final byCount = hubNotes[b.path]!.length.compareTo(
      hubNotes[a.path]!.length,
    );
    return byCount != 0 ? byCount : a.path.compareTo(b.path);
  });
  kept.addAll(hubs.take(maxNotes < 0 ? 0 : maxNotes ~/ 4).map((n) => n.path));
  return restrictNoteGraph(graph, kept);
}
