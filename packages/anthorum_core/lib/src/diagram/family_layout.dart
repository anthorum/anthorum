import '../tree_layout.dart';
import '../board.dart';

/// One person of a family tree: known parent ids and at most one spouse id.
/// A divorced ex-partner has no spouse link; sharing a child makes them a
/// couple of the tree all the same.
typedef FamilyPerson = ({String id, List<String> parents, String? spouse});

/// Size of a person card on a family board.
const familyCardWidth = 180.0;
const familyCardHeight = 80.0;

/// Gap between two partners (room for the joined line and the drop to the
/// children), between siblings, and between unrelated families in a row.
const familyPartnerGap = 80.0;
const familySiblingGap = 40.0;
const familyFamilyGap = 88.0;

/// Vertical space between two generations, where the connectors run.
const familyRowGap = 104.0;

const _margin = 32.0;

/// A partnership between two people, as genealogy files (GEDCOM FAM) keep
/// it: a person can have several, past and present.
///
/// [status] is `married`, `divorced`, `separated`, `widowed`, `partner`
/// (unmarried) or empty (unknown); [from] and [to] are dates or years as
/// written.
typedef FamilyPartnership = ({String a, String b, String status, String? from, String? to});

/// What a family tree knows beyond [FamilyPerson]: partnerships (beyond the
/// one `spouse`) and adoptive parents (person id -> parent ids).
class FamilyExtras {
  const FamilyExtras({this.partnerships = const [], this.adoptiveParents = const {}});
  final List<FamilyPartnership> partnerships;
  final Map<String, List<String>> adoptiveParents;
}

List<String> _knownParents(FamilyPerson p, Map<String, FamilyPerson> byId) =>
    (p.parents.where((q) => q != p.id && byId.containsKey(q)).toSet().toList()
      ..sort());

List<String> _knownAdoptive(FamilyPerson p, Map<String, FamilyPerson> byId, FamilyExtras extras) =>
    ((extras.adoptiveParents[p.id] ?? const <String>[])
        .where((q) => q != p.id && byId.containsKey(q))
        .toSet()
        .toList()
      ..sort());

/// Birth and adoptive parents together: both put a person below them.
List<String> _allParents(FamilyPerson p, Map<String, FamilyPerson> byId, FamilyExtras extras) =>
    ({..._knownParents(p, byId), ..._knownAdoptive(p, byId, extras)}.toList()..sort());

/// Generation (row) of every person, 0 at the top.
///
/// Spouses and co-parents (also divorced ones, who share a child) always share
/// a generation, so a partner without parents in the tree sits beside the
/// other partner rather than with the oldest generation. Parents are at least
/// one row above their children; within that, rows are chosen so parent to
/// child lines are as short as possible, which keeps siblings on one row and
/// moves a couple without parents down to just above their children.
Map<String, int> familyGenerations(List<FamilyPerson> people, {FamilyExtras extras = const FamilyExtras()}) {
  final byId = {for (final p in people) p.id: p};
  final ids = byId.keys.toList()..sort();
  if (ids.isEmpty) return {};

  // People who must share a row: spouses and co-parents.
  final root = {for (final id in ids) id: id};
  String find(String x) {
    while (root[x] != x) {
      root[x] = root[root[x]!]!;
      x = root[x]!;
    }
    return x;
  }

  void join(String a, String b) {
    a = find(a);
    b = find(b);
    if (a == b) return;
    if (a.compareTo(b) < 0) {
      root[b] = a;
    } else {
      root[a] = b;
    }
  }

  for (final id in ids) {
    final spouse = byId[id]!.spouse;
    if (spouse != null && spouse != id && byId.containsKey(spouse)) join(id, spouse);
    // Co-parents, unless one is the other's parent (bad data, or a
    // grandparent entered as a parent).
    for (final parents in [_knownParents(byId[id]!, byId), _knownAdoptive(byId[id]!, byId, extras)]) {
      for (var i = 0; i < parents.length; i++) {
        for (var j = i + 1; j < parents.length; j++) {
          final a = parents[i], b = parents[j];
          if (byId[a]!.parents.contains(b) || byId[b]!.parents.contains(a)) continue;
          join(a, b);
        }
      }
    }
  }
  for (final p in extras.partnerships) {
    if (p.a != p.b && byId.containsKey(p.a) && byId.containsKey(p.b)) join(p.a, p.b);
  }

  // Parent group -> child group, weighted by the number of person links.
  final upLinks = <String, List<String>>{}; // child person -> parent persons, sorted
  for (final id in ids) {
    upLinks[id] = _allParents(byId[id]!, byId, extras);
  }
  final groups = {for (final id in ids) find(id)}.toList()..sort();
  final members = <String, List<String>>{};
  for (final id in ids) {
    members.putIfAbsent(find(id), () => []).add(id);
  }

  // Drop links that close a cycle, following parents depth first in id order.
  final up = <String, Map<String, int>>{for (final g in groups) g: {}};
  final down = <String, Map<String, int>>{for (final g in groups) g: {}};
  final rank = <String, int>{};
  final onStack = <String>{};
  void visit(String g) {
    onStack.add(g);
    var r = 0;
    for (final m in members[g]!) {
      for (final p in upLinks[m]!) {
        final pg = find(p);
        if (pg == g || onStack.contains(pg)) continue;
        if (!rank.containsKey(pg)) visit(pg);
        up[g]![pg] = (up[g]![pg] ?? 0) + 1;
        down[pg]![g] = (down[pg]![g] ?? 0) + 1;
        if (rank[pg]! + 1 > r) r = rank[pg]! + 1;
      }
    }
    onStack.remove(g);
    rank[g] = r;
  }

  for (final g in groups) {
    if (!rank.containsKey(g)) visit(g);
  }

  // Shorten links: move a group (with the groups held to it by links of
  // length one) a row down or up while that lowers the total link length.
  // Every accepted move lowers an integer sum, so this ends.
  // The groups that must move with [start]: those tied to it by links of
  // length one in the direction of the move, or ([both]) in either direction.
  Set<String> closure(String start, int step, {bool both = false}) {
    final set = {start};
    final todo = [start];
    while (todo.isNotEmpty) {
      final g = todo.removeLast();
      for (final (next, dir) in [
        (step == 1 ? down : up, step),
        if (both) (step == 1 ? up : down, -step),
      ]) {
        for (final n in next[g]!.keys) {
          if ((rank[n]! - rank[g]!) * dir == 1 && set.add(n)) todo.add(n);
        }
      }
    }
    return set;
  }

  int gain(Set<String> set, int step) {
    // step +1: outgoing links shrink, incoming grow; step -1: the reverse.
    var delta = 0;
    for (final g in set) {
      for (final e in down[g]!.entries) {
        if (!set.contains(e.key)) delta -= e.value * step;
      }
      for (final e in up[g]!.entries) {
        if (!set.contains(e.key)) delta += e.value * step;
      }
    }
    return delta;
  }

  // Whether a move from g can pay off at all: some group it would carry has a
  // link with slack in the direction of the move (a long chain of tight links
  // never moves, and is not walked again and again). Cleared after a move.
  final slack = <(String, int), bool>{};
  bool hasSlack(String g, int step) {
    final key = (g, step);
    final known = slack[key];
    if (known != null) return known;
    slack[key] = false; // guards a revisit while walking
    var result = false;
    for (final n in (step == 1 ? down : up)[g]!.keys) {
      final length = (rank[n]! - rank[g]!) * step;
      if (length > 1 || (length == 1 && hasSlack(n, step))) {
        result = true;
        break;
      }
    }
    return slack[key] = result;
  }

  // Tight components (both variant), evaluated once each until a move.
  final componentOf = <String, Set<String>>{};
  final tried = {1: <Set<String>>{}, -1: <Set<String>>{}};

  bool apply(Set<String> set, int step) {
    if (gain(set, step) >= 0) return false;
    for (final s in set) {
      rank[s] = rank[s]! + step;
    }
    slack.clear();
    componentOf.clear();
    tried[1]!.clear();
    tried[-1]!.clear();
    return true;
  }

  for (var round = 0; round < 4 * groups.length + 8; round++) {
    var moved = false;
    for (final g in groups) {
      for (final step in const [1, -1]) {
        if (hasSlack(g, step) && apply(closure(g, step), step)) moved = true;
      }
      for (final step in const [1, -1]) {
        final component = componentOf[g] ??= () {
          final c = closure(g, 1, both: true);
          for (final m in c) {
            componentOf[m] = c;
          }
          return c;
        }();
        if (!tried[step]!.add(component)) continue;
        if (apply(component, step)) moved = true;
      }
    }
    if (!moved) break;
  }

  final low = rank.values.reduce((a, b) => a < b ? a : b);
  return {for (final id in ids) id: rank[find(id)]! - low};
}

/// A couple (or a single known parent) and the children under them.
/// [children] are by birth, [adopted] by adoption; [status], [from] and [to]
/// as in [FamilyPartnership] (`married` for a `spouse` link, empty when only
/// a shared child is known).
typedef FamilyUnion = ({
  String id,
  List<String> partners,
  List<String> children,
  List<String> adopted,
  String status,
  String? from,
  String? to,
});

/// Couples: the known parents of a child, spouses and partnerships (with or
/// without children). Sorted by id; partners and children sorted too.
List<FamilyUnion> familyUnions(List<FamilyPerson> people, {FamilyExtras extras = const FamilyExtras()}) {
  final byId = {for (final p in people) p.id: p};
  final children = <String, List<String>>{}, adopted = <String, List<String>>{};
  final partners = <String, List<String>>{};
  final status = <String, (String, String?, String?)>{};
  String key(List<String> ids) => 'u:${ids.join('+')}';

  for (final person in people) {
    final bio = person.parents.where(byId.containsKey).toSet().toList()..sort();
    if (bio.isNotEmpty) {
      partners[key(bio)] = bio;
      children.putIfAbsent(key(bio), () => []).add(person.id);
    }
    final adoptive = _knownAdoptive(person, byId, extras);
    if (adoptive.isNotEmpty) {
      partners[key(adoptive)] = adoptive;
      adopted.putIfAbsent(key(adoptive), () => []).add(person.id);
    }
  }
  for (final person in people) {
    final spouse = person.spouse;
    if (spouse == null || spouse == person.id || !byId.containsKey(spouse)) continue;
    final pair = [person.id, spouse]..sort();
    partners[key(pair)] = pair;
    status[key(pair)] = ('married', null, null);
  }
  for (final p in extras.partnerships) {
    if (p.a == p.b || !byId.containsKey(p.a) || !byId.containsKey(p.b)) continue;
    final pair = [p.a, p.b]..sort();
    partners[key(pair)] = pair;
    status[key(pair)] = (p.status, p.from, p.to);
  }

  final ids = partners.keys.toList()..sort();
  return [
    for (final id in ids)
      (
        id: id,
        partners: partners[id]!,
        children: (children[id] ?? <String>[])..sort(),
        adopted: (adopted[id] ?? <String>[])..sort(),
        status: status[id]?.$1 ?? '',
        from: status[id]?.$2,
        to: status[id]?.$3,
      ),
  ];
}

/// Top-left corner of every person card.
///
/// Generations are rows ([familyGenerations]). Partners sit side by side
/// (a person with two partners between them); couples and siblings are
/// ordered so parent to child lines cross as little as possible, and parents
/// are centred over their children.
Map<String, TreePosition> layoutFamily(List<FamilyPerson> people, {FamilyExtras extras = const FamilyExtras()}) =>
    _FamilyLayout(people, extras).positions;

class _FamilyLayout {
  _FamilyLayout(List<FamilyPerson> people, FamilyExtras extras) {
    for (final p in people) {
      byId[p.id] = p;
    }
    ids = byId.keys.toList()..sort();
    if (ids.isEmpty) return;
    generation = familyGenerations(people, extras: extras);
    for (final id in ids) {
      parents[id] = _allParents(byId[id]!, byId, extras);
      children[id] = [];
    }
    for (final id in ids) {
      for (final p in parents[id]!) {
        children[p]!.add(id);
      }
    }
    unions = familyUnions(people, extras: extras);
    _buildBlocks();
    _order();
    _place();
  }

  final byId = <String, FamilyPerson>{};
  late final List<String> ids;
  Map<String, int> generation = {};
  final parents = <String, List<String>>{};
  final children = <String, List<String>>{};
  List<FamilyUnion> unions = [];

  /// Rows of blocks; a block is a run of partners, left to right.
  final rows = <int, List<List<String>>>{};
  final positions = <String, TreePosition>{};

  void _buildBlocks() {
    final partnersOf = <String, Set<String>>{};
    for (final u in unions) {
      for (final a in u.partners) {
        for (final b in u.partners) {
          if (a != b && generation[a] == generation[b]) {
            partnersOf.putIfAbsent(a, () => {}).add(b);
          }
        }
      }
    }
    final placed = <String>{};
    for (final id in ids) {
      if (placed.contains(id)) continue;
      // The connected partners of id.
      final component = <String>{id};
      final todo = [id];
      while (todo.isNotEmpty) {
        for (final n in partnersOf[todo.removeLast()] ?? const <String>{}) {
          if (component.add(n)) todo.add(n);
        }
      }
      final sorted = component.toList()..sort();
      // Walk it as a path from an end, so each couple is adjacent.
      final start = sorted.firstWhere(
        (m) => (partnersOf[m]?.length ?? 0) <= 1,
        orElse: () => sorted.first,
      );
      final block = <String>[];
      final seen = <String>{};
      void walk(String m) {
        if (!seen.add(m)) return;
        block.add(m);
        for (final n in (partnersOf[m]?.toList() ?? <String>[])..sort()) {
          walk(n);
        }
      }

      walk(start);
      placed.addAll(block);
      rows.putIfAbsent(generation[id]!, () => []).add(block);
    }
  }

  // --- Ordering: barycentre sweeps, keeping the order with fewest crossings.

  Map<String, double> _slots() {
    final slot = <String, double>{};
    for (final row in rows.values) {
      var i = 0;
      for (final block in row) {
        for (final m in block) {
          slot[m] = (i++).toDouble();
        }
      }
    }
    return slot;
  }

  /// Crossings of parent to child lines between neighbouring rows, then
  /// (as a tie break) how far apart parents and children sit.
  double _crossings() {
    final slot = _slots();
    var total = 0.0;
    final byRow = <int, List<(double, double)>>{};
    for (final c in ids) {
      for (final p in parents[c]!) {
        if (generation[c]! - generation[p]! != 1) continue;
        byRow.putIfAbsent(generation[p]!, () => []).add((slot[p]!, slot[c]!));
      }
    }
    for (final edges in byRow.values) {
      for (final (a, b) in edges) {
        total += (a - b).abs() / 1000;
      }
      for (var i = 0; i < edges.length; i++) {
        for (var j = i + 1; j < edges.length; j++) {
          final (a1, b1) = edges[i];
          final (a2, b2) = edges[j];
          if ((a1 - a2) * (b1 - b2) < 0) total++;
        }
      }
    }
    return total;
  }

  double? _mean(Iterable<double> values) {
    var sum = 0.0, n = 0;
    for (final v in values) {
      sum += v;
      n++;
    }
    return n == 0 ? null : sum / n;
  }

  void _sweep(int g, bool downward) {
    final row = rows[g];
    if (row == null) return;
    final slot = _slots();
    final keyed = <(double, int, List<String>)>[];
    for (var i = 0; i < row.length; i++) {
      final block = row[i];
      if (downward && block.length > 1) {
        // Each partner towards their own parents.
        double? side(String m) => _mean(parents[m]!.map((p) => slot[p]!));
        final first = side(block.first), last = side(block.last);
        if (first != null && last != null && first > last) {
          row[i] = block.reversed.toList();
        }
      }
      final links = [
        for (final m in row[i])
          for (final n in downward ? parents[m]! : children[m]!) slot[n]!,
      ];
      final own = _mean(row[i].map((m) => slot[m]!))!;
      keyed.add((_mean(links) ?? own, i, row[i]));
    }
    keyed.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    rows[g] = [for (final k in keyed) k.$3];
  }

  void _transpose() {
    for (final g in rows.keys.toList()..sort()) {
      final row = rows[g]!;
      for (var i = 0; i + 1 < row.length; i++) {
        final before = _crossings();
        final a = row[i];
        row[i] = row[i + 1];
        row[i + 1] = a;
        if (_crossings() >= before) {
          row[i + 1] = row[i];
          row[i] = a;
        }
      }
    }
  }

  void _order() {
    final gens = rows.keys.toList()..sort();
    Map<int, List<List<String>>> snapshot() => {
      for (final e in rows.entries) e.key: [for (final b in e.value) [...b]],
    };
    var best = snapshot();
    var bestCrossings = _crossings();
    for (var round = 0; round < 8; round++) {
      for (final g in gens.skip(1)) {
        _sweep(g, true);
      }
      for (final g in gens.reversed.skip(1)) {
        _sweep(g, false);
      }
      if (ids.length <= 120) _transpose();
      final c = _crossings();
      if (c < bestCrossings) {
        bestCrossings = c;
        best = snapshot();
      }
    }
    rows
      ..clear()
      ..addAll(best);
    // A single down pass orients couples towards their parents.
    for (final g in gens.skip(1)) {
      for (var i = 0; i < rows[g]!.length; i++) {
        final block = rows[g]![i];
        if (block.length < 2) continue;
        final slot = _slots();
        double? side(String m) => _mean(parents[m]!.map((p) => slot[p]!));
        final first = side(block.first), last = side(block.last);
        if (first != null && last != null && first > last) {
          rows[g]![i] = block.reversed.toList();
        }
      }
    }
  }

  // --- Placement: blocks keep their order; each pass moves blocks as close
  // as the gaps allow to their parents (down) or children (up).

  final left = <List<String>, double>{};

  double _offset(List<String> block, String m) =>
      block.indexOf(m) * (familyCardWidth + familyPartnerGap);
  double _width(List<String> block) =>
      block.length * familyCardWidth + (block.length - 1) * familyPartnerGap;
  double _centre(String m) {
    final block = _blockOf[m]!;
    return left[block]! + _offset(block, m) + familyCardWidth / 2;
  }

  final _blockOf = <String, List<String>>{};

  double _gap(List<String> a, List<String> b) {
    Set<String> parentSets(List<String> block) =>
        {for (final m in block) if (parents[m]!.isNotEmpty) parents[m]!.join('+')};
    return parentSets(a).intersection(parentSets(b)).isNotEmpty
        ? familySiblingGap
        : familyFamilyGap;
  }

  /// Weighted isotonic regression (pool adjacent violators): the closest
  /// lefts to [want] that keep order and gaps.
  void _fit(List<List<String>> row, List<double> want, List<double> weight) {
    final offsets = <double>[0];
    for (var i = 1; i < row.length; i++) {
      offsets.add(offsets[i - 1] + _width(row[i - 1]) + _gap(row[i - 1], row[i]));
    }
    final values = <double>[], weights = <double>[], sizes = <int>[];
    for (var i = 0; i < row.length; i++) {
      values.add(want[i] - offsets[i]);
      weights.add(weight[i]);
      sizes.add(1);
      while (values.length > 1 && values[values.length - 2] > values.last) {
        final w = weights[weights.length - 2] + weights.last;
        final v = (values[values.length - 2] * weights[weights.length - 2] +
                values.last * weights.last) /
            w;
        final s = sizes[sizes.length - 2] + sizes.last;
        values.removeLast();
        weights.removeLast();
        sizes.removeLast();
        values.last = v;
        weights.last = w;
        sizes.last = s;
      }
    }
    var i = 0;
    for (var k = 0; k < values.length; k++) {
      for (var j = 0; j < sizes[k]; j++, i++) {
        left[row[i]] = values[k] + offsets[i];
      }
    }
  }

  void _pass(int g, bool downward) {
    final row = rows[g];
    if (row == null) return;
    final want = <double>[], weight = <double>[];
    for (var i = 0; i < row.length; i++) {
      var block = row[i];
      final asks = <double>[];
      if (downward) {
        double? target(String m) =>
            _mean(parents[m]!.map(_centre));
        if (block.length > 1) {
          // Turn a couple so each partner is nearer their own parents.
          double cost(List<String> b) {
            var c = 0.0;
            for (final m in b) {
              final t = target(m);
              if (t != null) {
                c += (t - (left[block]! + _offset(b, m) + familyCardWidth / 2)).abs();
              }
            }
            return c;
          }

          final flipped = block.reversed.toList();
          if (cost(flipped) < cost(block) - 0.5) {
            left[flipped] = left.remove(block)!;
            for (final m in flipped) {
              _blockOf[m] = flipped;
            }
            row[i] = flipped;
            block = flipped;
          }
        }
        for (final m in block) {
          final t = target(m);
          if (t != null) asks.add(t - _offset(block, m) - familyCardWidth / 2);
        }
      } else {
        for (final u in unions) {
          final kids = [...u.children, ...u.adopted];
          if (kids.isEmpty || !u.partners.any(block.contains)) continue;
          final inBlock = u.partners.where(block.contains).toList();
          final anchor = _mean(inBlock.map((m) => _offset(block, m)))! + familyCardWidth / 2;
          asks.add(_mean(kids.map(_centre))! - anchor);
        }
      }
      want.add(_mean(asks) ?? left[block]!);
      weight.add(asks.isEmpty ? 0.25 : asks.length.toDouble());
    }
    _fit(row, want, weight);
  }

  void _place() {
    final gens = rows.keys.toList()..sort();
    for (final g in gens) {
      var x = 0.0;
      List<String>? previous;
      for (final block in rows[g]!) {
        if (previous != null) x += _gap(previous, block);
        left[block] = x;
        for (final m in block) {
          _blockOf[m] = block;
        }
        x += _width(block);
        previous = block;
      }
    }
    for (var round = 0; round < 8; round++) {
      for (final g in gens.skip(1)) {
        _pass(g, true);
      }
      for (final g in gens.reversed.skip(1)) {
        _pass(g, false);
      }
    }
    final minLeft = left.values.reduce((a, b) => a < b ? a : b);
    for (final g in gens) {
      for (final block in rows[g]!) {
        for (final m in block) {
          positions[m] = TreePosition(
            (left[block]! - minLeft + _offset(block, m) + _margin).roundToDouble(),
            _margin + g * (familyCardHeight + familyRowGap),
          );
        }
      }
    }
  }
}

/// Which way generations run on a family board: [down] puts the oldest at
/// the top (rows), [right] puts the oldest on the left (columns), like a
/// timeline.
enum FamilyDirection { down, right }

/// Space between two generation columns in [FamilyDirection.right].
const familyColumnGap = 96.0;

/// Gap between two cards of one column in [FamilyDirection.right].
const familyColumnCardGap = 24.0;

/// Years between the ticks of a year ruler.
const familyYearTick = 10;

/// Board units per year on a tree drawn by birth year.
double familyYearSpacing(FamilyDirection direction) => direction == FamilyDirection.right
    ? (familyCardWidth + familyColumnGap) / 25
    : (familyCardHeight + familyRowGap) / 25;

/// A classic family tree as a free board: person cards in generations,
/// partners side by side joined by a line, and from each couple a line to a
/// bar beside their children, with a line to each child. Connectors only run
/// horizontally or vertically; their corners are zero-size 'point' cards.
///
/// The partner line is solid for a marriage (or when only a shared child is
/// known), dashed once divorced or separated, dotted for unmarried partners,
/// and labelled with its dates. Lines to adopted children are dashed.
///
/// [direction] turns generations into rows (oldest at the top) or columns
/// (oldest on the left). With [bornYears], generations give way to time:
/// each couple sits at its birth year (the mean of the partners' known
/// years; a guess from parents, children or the generation without one),
/// always after its parents, and 'text' cards with `extra.role == 'year'`
/// mark a ruler every [familyYearTick] years. People in [faded] get
/// `extra.faded`, [focus] gets `extra.focus`.
Board familyBoard(
  List<FamilyPerson> people, {
  required String Function(String id) titleOf,
  String Function(String id)? bodyOf,
  FamilyExtras extras = const FamilyExtras(),
  FamilyDirection direction = FamilyDirection.down,
  Map<String, int>? bornYears,
  Set<String> faded = const {},
  String? focus,
}) {
  final layout = layoutFamily(people, extras: extras);
  final ids = layout.keys.toList()..sort();
  final right = direction == FamilyDirection.right;
  // Layout space: cross runs along a generation, main across generations.
  final mainSize = right ? familyCardWidth : familyCardHeight;
  final crossSize = right ? familyCardHeight : familyCardWidth;
  final mainGap = right ? familyColumnGap : familyRowGap;
  // Columns are packed by card height: the same order and the same share
  // of space, scaled so the closest neighbours keep [familyColumnCardGap].
  final crossScale = right ? (familyCardHeight + familyColumnCardGap) / (familyCardWidth + familySiblingGap) : 1.0;
  final generation = {for (final id in ids) id: ((layout[id]!.y - 32) / (familyCardHeight + familyRowGap)).round()};
  final cross = {for (final id in ids) id: (layout[id]!.x * crossScale).roundToDouble()};
  final main = {for (final id in ids) id: 32 + generation[id]! * (mainSize + mainGap)};
  final unions = familyUnions(people, extras: extras);
  List<String> kids(FamilyUnion u) => [...u.children, ...u.adopted]..sort();

  final cards = <BoardCard>[];
  (double, double) at(double c, double m) => right ? (m, c) : (c, m);
  if (bornYears != null && ids.isNotEmpty) {
    // The year at main position 32; then a tick every [familyYearTick] years.
    final first = _placeByYear(ids, unions, generation, cross, main, bornYears, mainSize, crossSize, mainGap);
    final perYear = familyYearSpacing(direction);
    final last = first + (main.values.reduce((a, b) => a > b ? a : b) + mainSize - 32) / perYear;
    final top = cross.values.reduce((a, b) => a < b ? a : b) - (right ? 40 : 96);
    for (var y = (first / familyYearTick).ceil() * familyYearTick; y <= last; y += familyYearTick) {
      final (x, yy) = at(top, 32 + (y - first) * perYear);
      cards.add(
        BoardCard(
          id: 'year:$y',
          type: 'text',
          text: '$y',
          x: x.roundToDouble(),
          y: yy.roundToDouble(),
          w: right ? 48 : 64,
          h: 24,
          extra: {'role': 'year', 'axis': right ? 'x' : 'y'},
        ),
      );
    }
  }
  for (final id in ids) {
    final (x, y) = at(cross[id]!, main[id]!);
    cards.add(
      BoardCard(
        id: id,
        type: 'person',
        ref: id,
        x: x,
        y: y,
        w: familyCardWidth,
        h: familyCardHeight,
        extra: {if (faded.contains(id)) 'faded': true, if (id == focus) 'focus': true},
      ),
    );
  }
  final edges = <BoardEdge>[];
  BoardCard point(String id, double c, double m) {
    final (x, y) = at(c, m);
    return BoardCard(id: id, type: 'point', x: x, y: y, w: 0, h: 0);
  }

  BoardEdge line(String id, String from, String to, {String style = 'solid', String label = ''}) => BoardEdge(
    id: id,
    from: from,
    to: to,
    label: label,
    extra: {'head': 'none', if (style != 'solid') 'style': style},
  );
  double centre(String id) => cross[id]! + crossSize / 2;

  // Where each couple's line starts, and the span of its children's bar.
  final drops = <String, double>{};
  final spans = <String, (double, double)>{};
  for (final u in unions) {
    final x = u.partners.map(centre).reduce((a, b) => a + b) / u.partners.length;
    drops[u.id] = x;
    if (kids(u).isEmpty) continue;
    var lo = x, hi = x;
    for (final c in kids(u)) {
      final cx = centre(c);
      if (cx < lo) lo = cx;
      if (cx > hi) hi = cx;
    }
    spans[u.id] = (lo, hi);
  }
  // Bars of one generation (couples at one place) that overlap get their
  // own lanes.
  final lanes = <String, (int, int)>{};
  final byRow = <double, List<FamilyUnion>>{};
  for (final u in unions) {
    if (kids(u).isEmpty) continue;
    byRow.putIfAbsent(main[u.partners.first]!, () => []).add(u);
  }
  for (final row in byRow.values) {
    row.sort((a, b) {
      final c = spans[a.id]!.$1.compareTo(spans[b.id]!.$1);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    final ends = <double>[];
    for (final u in row) {
      final (lo, hi) = spans[u.id]!;
      var lane = ends.indexWhere((end) => end + 12 < lo);
      if (lane < 0) {
        lane = ends.length;
        ends.add(hi);
      } else {
        ends[lane] = hi;
      }
      lanes[u.id] = (lane, 0);
    }
    for (final u in row) {
      lanes[u.id] = (lanes[u.id]!.$1, ends.length);
    }
  }

  for (final u in unions) {
    final top = main[u.partners.first]!;
    final x = drops[u.id]!;
    String from;
    if (u.partners.length == 1) {
      from = u.partners.single;
    } else {
      cards.add(point(u.id, x, top + mainSize / 2));
      final style = switch (u.status) {
        'divorced' || 'separated' => 'dashed',
        'partner' => 'dotted',
        _ => 'solid',
      };
      final label = partnershipLabel(u.status, u.from, u.to);
      if (u.partners.length == 2) {
        // One line between the partners, through the point the drop starts at.
        edges.add(line('e:${u.id}', u.partners[0], u.partners[1], style: style, label: label));
      } else {
        for (final partner in u.partners) {
          edges.add(line('e:$partner>${u.id}', partner, u.id, style: style));
        }
      }
      from = u.id;
    }
    if (kids(u).isEmpty) continue;
    final (lane, count) = lanes[u.id]!;
    final end = top + mainSize;
    final room = kids(u).map((c) => main[c]!).reduce((a, b) => a < b ? a : b) - end;
    final barM = (end + room * (lane + 1) / (count + 1)).roundToDouble();
    final bar = '${u.id}:bar';
    final onlyAdopted = u.children.isEmpty;
    cards.add(point(bar, x, barM));
    edges.add(line('e:$from>$bar', from, bar, style: onlyAdopted ? 'dashed' : 'solid'));
    final stops = <(double, String)>[(x, bar)];
    for (final c in kids(u)) {
      final stop = '$bar:$c';
      cards.add(point(stop, centre(c), barM));
      stops.add((centre(c), stop));
      edges.add(line('e:${u.id}>$c', stop, c, style: u.adopted.contains(c) ? 'dashed' : 'solid'));
    }
    stops.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    for (var i = 1; i < stops.length; i++) {
      if (stops[i].$1 == stops[i - 1].$1) continue;
      edges.add(
        line(
          'e:${stops[i - 1].$2}>${stops[i].$2}',
          stops[i - 1].$2,
          stops[i].$2,
          style: onlyAdopted ? 'dashed' : 'solid',
        ),
      );
    }
  }
  return straightFamilyLines(
    Board(id: 'family', title: 'Family tree', layout: 'free', cards: cards, edges: edges),
  );
}

/// The largest sideways step [straightFamilyLines] takes out of a line.
const _smallStep = 16.0;

/// [board] without the small step in a couple's line to their only child.
///
/// A person with two partners cannot be centred over the children of both:
/// each child ends up a few pixels beside its parents' middle. The line then
/// starts right above the child instead, still between the two parents. Only
/// connector points move, never a card, so a saved tree can be drawn this
/// way too.
Board straightFamilyLines(Board board) {
  final points = {
    for (final c in board.cards)
      if (c.type == 'point') c.id: c,
  };
  final moved = <String, BoardCard>{};
  for (final start in points.values) {
    final bar = points['${start.id}:bar'];
    if (bar == null) continue;
    final stops = [
      for (final c in points.values)
        if (c.id.startsWith('${bar.id}:')) c,
    ];
    if (stops.length != 1) continue;
    final dx = stops.single.x - bar.x, dy = stops.single.y - bar.y;
    // Down: the line runs along x; right: along y.
    final down = start.x == bar.x && dy == 0 && dx != 0 && dx.abs() <= _smallStep;
    final right = start.y == bar.y && dx == 0 && dy != 0 && dy.abs() <= _smallStep;
    if (!down && !right) continue;
    for (final c in [start, bar]) {
      moved[c.id] = c.copyWith(x: c.x + dx, y: c.y + dy);
    }
  }
  if (moved.isEmpty) return board;
  bool samePlace(String from, String to) {
    final a = moved[from] ?? points[from], b = moved[to] ?? points[to];
    return a != null && b != null && a.x == b.x && a.y == b.y;
  }

  return Board.fromJson({
    ...board.toJson(),
    'cards': [for (final c in board.cards) (moved[c.id] ?? c).toJson()],
    // A piece between two points that are now at one place has no length.
    'edges': [
      for (final e in board.edges)
        if (!samePlace(e.from, e.to)) e.toJson(),
    ],
  });
}

/// Moves [main] onto a time axis: see [familyBoard]. Partners (people joined
/// by a union, in one generation) move together; a couple keeps
/// [mainGap] / 2 after its parents' cards, and a couple that would cover an
/// earlier placed card moves on past it. Returns the year at main 32.
double _placeByYear(
  List<String> ids,
  List<FamilyUnion> unions,
  Map<String, int> generation,
  Map<String, double> cross,
  Map<String, double> main,
  Map<String, int> years,
  double mainSize,
  double crossSize,
  double mainGap,
) {
  final (:members, :parentGroups, :year) = _coupleYears(ids, unions, generation, years);
  final groups = members.keys.toList()..sort();

  final perYear = (mainSize + mainGap) / 25;
  final first = year.values.reduce((a, b) => a < b ? a : b);
  final order = [...groups]
    ..sort((a, b) {
      final c = generation[a]!.compareTo(generation[b]!);
      if (c != 0) return c;
      final d = year[a]!.compareTo(year[b]!);
      return d != 0 ? d : a.compareTo(b);
    });
  final placed = <(double, double, double)>[]; // cross lo, cross hi, main
  final groupMain = <String, double>{};
  for (final g in order) {
    var m = 32 + (year[g]! - first) * perYear;
    for (final p in parentGroups[g]!) {
      final after = groupMain[p]! + mainSize + mainGap / 2;
      if (after > m) m = after;
    }
    final lo = members[g]!.map((id) => cross[id]!).reduce((a, b) => a < b ? a : b);
    final hi = members[g]!.map((id) => cross[id]! + crossSize).reduce((a, b) => a > b ? a : b);
    // Walk past any placed card this couple would cover.
    for (var moved = true; moved;) {
      moved = false;
      for (final (plo, phi, pm) in placed) {
        if (plo < hi && lo < phi && pm < m + mainSize && m < pm + mainSize) {
          m = pm + mainSize + 16;
          moved = true;
        }
      }
    }
    m = m.roundToDouble();
    groupMain[g] = m;
    for (final id in members[g]!) {
      main[id] = m;
      placed.add((cross[id]!, cross[id]! + crossSize, m));
    }
  }
  return first;
}

/// The birth year Years places each person at: the mean of the known years of
/// a couple (partners of one generation), else a guess from parents (+25),
/// children (-25), the generation or a neighbouring one. With no year in the
/// whole tree it is 25 per generation, counted from 0.
Map<String, double> familyYearGuesses(
  List<FamilyPerson> people, {
  FamilyExtras extras = const FamilyExtras(),
  Map<String, int> bornYears = const {},
}) {
  final ids = {for (final p in people) p.id}.toList()..sort();
  final couples = _coupleYears(
    ids,
    familyUnions(people, extras: extras),
    familyGenerations(people, extras: extras),
    bornYears,
  );
  return {
    for (final g in couples.members.entries)
      for (final id in g.value) id: couples.year[g.key]!,
  };
}

/// Couples of one generation (keyed by their first id), the couples above each
/// and a year for every couple: see [familyYearGuesses].
({Map<String, List<String>> members, Map<String, Set<String>> parentGroups, Map<String, double> year}) _coupleYears(
  List<String> ids,
  List<FamilyUnion> unions,
  Map<String, int> generation,
  Map<String, int> years,
) {
  // Couples: partners of one generation.
  final root = {for (final id in ids) id: id};
  String find(String x) {
    while (root[x] != x) {
      x = root[x] = root[root[x]!]!;
    }
    return x;
  }

  for (final u in unions) {
    for (final p in u.partners.skip(1)) {
      if (generation[p] != generation[u.partners.first]) continue;
      final a = find(u.partners.first), b = find(p);
      if (a != b) root[a.compareTo(b) < 0 ? b : a] = a.compareTo(b) < 0 ? a : b;
    }
  }
  final members = <String, List<String>>{};
  for (final id in ids) {
    members.putIfAbsent(find(id), () => []).add(id);
  }
  final groups = members.keys.toList()..sort();
  final parentGroups = {for (final g in groups) g: <String>{}};
  final childGroups = {for (final g in groups) g: <String>{}};
  for (final u in unions) {
    for (final c in [...u.children, ...u.adopted]) {
      for (final p in u.partners) {
        final pg = find(p), cg = find(c);
        if (pg == cg || generation[p]! >= generation[c]!) continue;
        parentGroups[cg]!.add(pg);
        childGroups[pg]!.add(cg);
      }
    }
  }

  // A year for every couple: its own, else a guess from parents (+25),
  // children (-25), or the mean of its generation.
  double? mean(Iterable<num> xs) => xs.isEmpty ? null : xs.reduce((a, b) => a + b) / xs.length;
  final year = <String, double>{
    for (final g in groups) g: ?mean([for (final m in members[g]!) ?years[m]]),
  };
  for (var round = 0; round < groups.length && year.length < groups.length; round++) {
    var changed = false;
    for (final g in groups) {
      if (year.containsKey(g)) continue;
      final guess =
          mean([
            for (final p in parentGroups[g]!)
              if (year[p] case final y?) y + 25,
          ]) ??
          mean([
            for (final c in childGroups[g]!)
              if (year[c] case final y?) y - 25,
          ]);
      if (guess != null) {
        year[g] = guess;
        changed = true;
      }
    }
    if (!changed) break;
  }
  final byGeneration = <int, List<double>>{};
  for (final g in groups) {
    if (year[g] case final y?) byGeneration.putIfAbsent(generation[g]!, () => []).add(y);
  }
  final known = byGeneration.keys.toList()..sort();
  for (final g in groups) {
    if (year.containsKey(g)) continue;
    final gen = generation[g]!;
    if (byGeneration[gen] case final ys?) {
      year[g] = mean(ys)!;
    } else if (known.isNotEmpty) {
      final near = known.reduce((a, b) => (a - gen).abs() <= (b - gen).abs() ? a : b);
      year[g] = mean(byGeneration[near]!)! + (gen - near) * 25;
    } else {
      year[g] = gen * 25.0;
    }
  }
  return (members: members, parentGroups: parentGroups, year: year);
}

/// A short label for a partnership line: `m. 1998`, `div. 2015`,
/// `1998–2015`, `wid. 2020`; empty without dates.
String partnershipLabel(String status, String? from, String? to) {
  String year(String? d) => d == null ? '' : (RegExp(r'\d{4}').firstMatch(d)?[0] ?? d.trim());
  final f = year(from), t = year(to);
  if (f.isNotEmpty && t.isNotEmpty) return '$f–$t';
  return switch (status) {
    'divorced' || 'separated' when t.isNotEmpty => 'div. $t',
    'widowed' when t.isNotEmpty => 'wid. $t',
    _ when f.isNotEmpty => status == 'partner' ? 'since $f' : 'm. $f',
    _ when t.isNotEmpty => 'until $t',
    _ => '',
  };
}
