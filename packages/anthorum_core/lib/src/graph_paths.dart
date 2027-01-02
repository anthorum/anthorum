// Feature: graph_claims
// How two things of a graph connect, and what is close to one but not linked
// to it (docs/graph-format.md, "Ways"). One function for the app, `explore`
// and the repo map. Pure: no storage, no Flutter.

import 'dart:collection';
import 'dart:math' as math;

import 'graph.dart';
import 'knowledge.dart' show KnowledgeStatus;
import 'models.dart';
import 'table/task_timeline.dart' show isTaskClosed;

/// One step of a way: the edge [by] joins [from] and [to], and points that way
/// when [forward].
typedef WayStep<E> = ({String from, String to, E by, bool forward});

/// A node that shares [shared] with another one, the most telling first.
typedef CloseNode = ({String id, List<String> shared});

/// The edges of a graph, walked in both directions.
class GraphWays<E> {
  GraphWays(Iterable<({String from, String to, E by})> edges) {
    for (final e in edges) {
      if (e.from == e.to) continue;
      // The first edge between two nodes names the step.
      (_next[e.from] ??= {}).putIfAbsent(e.to, () => (by: e.by, forward: true));
      (_next[e.to] ??= {}).putIfAbsent(
        e.from,
        () => (by: e.by, forward: false),
      );
    }
  }

  final _next = <String, Map<String, ({E by, bool forward})>>{};

  /// The best way from [a] to [b]: empty when they are the same, null when
  /// there is none. Each step costs 1. Passing through a node costs more the
  /// more neighbours it has: otherwise nearly every way runs through the
  /// busiest tag, which says nothing. A direct edge always wins.
  List<WayStep<E>>? between(String a, String b) {
    if (a == b) return const [];
    if (!_next.containsKey(a) || !_next.containsKey(b)) return null;
    final cost = {a: 0.0};
    final previous = <String, String>{};
    final done = <String>{};
    final open = SplayTreeSet<(double, String)>((x, y) {
      final byCost = x.$1.compareTo(y.$1);
      return byCost != 0 ? byCost : x.$2.compareTo(y.$2);
    })..add((0, a));
    while (open.isNotEmpty) {
      final first = open.first;
      open.remove(first);
      final (sofar, at) = first;
      if (!done.add(at)) continue;
      if (at == b) {
        final way = <WayStep<E>>[];
        for (var to = b; to != a; to = previous[to]!) {
          final from = previous[to]!;
          final edge = _next[from]![to]!;
          way.add((from: from, to: to, by: edge.by, forward: edge.forward));
        }
        return way.reversed.toList();
      }
      final neighbours = _next[at]!;
      final through = at == a ? 0.0 : math.log(neighbours.length) / 4;
      for (final to in neighbours.keys) {
        if (done.contains(to)) continue;
        final next = sofar + through + 1;
        if (next < (cost[to] ?? double.infinity)) {
          cost[to] = next;
          previous[to] = at;
          open.add((next, to));
        }
      }
    }
    return null;
  }

  /// The nodes that share neighbours with [a] but have no edge with it, closest
  /// first; only those [keep] allows. A shared neighbour counts less the more
  /// neighbours it has (Adamic and Adar, 2003).
  List<CloseNode> closeTo(
    String a, {
    int limit = 10,
    bool Function(String id)? keep,
  }) {
    final mine = _next[a] ?? const {};
    double worth(String id) => 1 / math.log(math.max(2, _next[id]!.length));
    final scores = <String, double>{};
    for (final shared in mine.keys) {
      for (final id in _next[shared]!.keys) {
        if (id == a || mine.containsKey(id) || !(keep?.call(id) ?? true)) {
          continue;
        }
        scores[id] = (scores[id] ?? 0) + worth(shared);
      }
    }
    final ids = scores.keys.toList()
      ..sort((x, y) {
        final byScore = scores[y]!.compareTo(scores[x]!);
        return byScore != 0 ? byScore : x.compareTo(y);
      });
    return [
      for (final id in ids.take(limit))
        (
          id: id,
          shared:
              [
                for (final n in mine.keys)
                  if (_next[id]!.containsKey(n)) n,
              ]..sort((x, y) {
                final byWorth = worth(y).compareTo(worth(x));
                return byWorth != 0 ? byWorth : x.compareTo(y);
              }),
        ),
    ];
  }
}

/// The ways of a box: its pages (by path) with the tags, papers and
/// repositories that join them. Suggested links are no way.
GraphWays<GraphEdge> waysOfBox(VaultIndex index) => GraphWays([
  for (final e in buildNoteGraph(index).edges)
    if (e.status == KnowledgeStatus.accepted) (from: e.from, to: e.to, by: e),
]);

/// Page path to its number of open tasks.
Map<String, int> openTasksByPage(Iterable<TaskRef> tasks) {
  final open = <String, int>{};
  for (final task in tasks) {
    if (!isTaskClosed(task)) {
      open.update(task.notePath, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  return open;
}
