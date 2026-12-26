/// Pen strokes, groups and locks of a whiteboard. Pure functions on [Board];
/// nothing here draws.
library;

import 'dart:math' as math;

import 'board.dart';
import 'board_stroke.dart';

export 'board_stroke.dart';

/// Drops points that add less than [tolerance] board units to the shape and
/// less than [pressureTolerance] to the pressure (Ramer-Douglas-Peucker). The
/// first and last points stay.
List<InkPoint> thinPoints(
  List<InkPoint> points, {
  double tolerance = 0.5,
  double pressureTolerance = 0.05,
}) {
  if (points.length < 3) return points;
  final keep = <int>{0, points.length - 1};
  // A list instead of recursion: a long stroke must not overflow the stack.
  final spans = [(0, points.length - 1)];
  while (spans.isNotEmpty) {
    final (from, to) = spans.removeLast();
    final a = points[from], b = points[to];
    final dx = b.x - a.x, dy = b.y - a.y;
    final length = dx * dx + dy * dy;
    var worst = 1.0;
    int? at;
    for (var i = from + 1; i < to; i++) {
      final p = points[i];
      final t = length == 0
          ? 0.0
          : (((p.x - a.x) * dx + (p.y - a.y) * dy) / length).clamp(0.0, 1.0);
      final ex = p.x - a.x - dx * t, ey = p.y - a.y - dy * t;
      final off = math.max(
        math.sqrt(ex * ex + ey * ey) / tolerance,
        (p.pressure - a.pressure - (b.pressure - a.pressure) * t).abs() /
            pressureTolerance,
      );
      if (off > worst) {
        worst = off;
        at = i;
      }
    }
    if (at == null) continue;
    keep.add(at);
    spans
      ..add((from, at))
      ..add((at, to));
  }
  return [
    for (var i = 0; i < points.length; i++)
      if (keep.contains(i)) points[i],
  ];
}

/// The parts of [points] outside the circle, cut where the line crosses it.
/// Null when the circle does not touch the line.
List<List<InkPoint>>? _cut(List<InkPoint> points, num x, num y, num radius) {
  bool inside(InkPoint p) {
    final dx = p.x - x, dy = p.y - y;
    return dx * dx + dy * dy < radius * radius;
  }

  if (points.length == 1) return inside(points.single) ? [] : null;
  final parts = <List<InkPoint>>[];
  var part = <InkPoint>[];
  var touched = false;
  void close() {
    if (part.length > 1) parts.add(part);
    part = [];
  }

  for (var i = 0; i + 1 < points.length; i++) {
    final a = points[i], b = points[i + 1];
    final dx = b.x - a.x, dy = b.y - a.y;
    final fx = a.x - x, fy = a.y - y;
    // Where |a + t(b - a) - centre| = radius.
    final qa = dx * dx + dy * dy;
    final qb = 2 * (fx * dx + fy * dy);
    final root = qb * qb - 4 * qa * (fx * fx + fy * fy - radius * radius);
    // The stretch of this segment inside the circle; none while enter >= leave.
    var enter = 1.0, leave = 0.0;
    if (qa == 0) {
      if (inside(a)) (enter, leave) = (0.0, 1.0);
    } else if (root > 0) {
      enter = math.max(0.0, (-qb - math.sqrt(root)) / (2 * qa));
      leave = math.min(1.0, (-qb + math.sqrt(root)) / (2 * qa));
    }
    InkPoint at(double t) => InkPoint(
      a.x + dx * t,
      a.y + dy * t,
      a.pressure + (b.pressure - a.pressure) * t,
    );
    if (enter >= leave) {
      if (part.isEmpty) part.add(a);
      part.add(b);
      continue;
    }
    touched = true;
    if (enter > 0) {
      if (part.isEmpty) part.add(a);
      part.add(at(enter));
    }
    close();
    if (leave < 1) part = [at(leave), b];
  }
  close();
  return touched ? parts : null;
}

extension BoardInk on Board {
  Board addStroke(BoardStroke stroke) =>
      copyWith(strokes: [...strokes, stroke], schema: 2);

  /// Erases a whole stroke. A locked one stays.
  Board removeStroke(String id) => copyWith(
    strokes: [
      for (final s in strokes)
        if (s.id != id || s.locked) s,
    ],
  );

  /// Cuts what lies within [radius] of ([x], [y]) out of every unlocked
  /// stroke, or of those in [ids]. A stroke cut in the middle becomes two, in
  /// the same place of the drawing order: the first keeps its id. Returns this
  /// board when nothing is touched.
  Board eraseInk(num x, num y, num radius, {Set<String>? ids}) {
    final used = {for (final c in cards) c.id, for (final s in strokes) s.id};
    final next = <BoardStroke>[];
    var changed = false;
    for (final stroke in strokes) {
      final parts = stroke.locked || !(ids?.contains(stroke.id) ?? true)
          ? null
          : _cut(stroke.points, x, y, radius);
      if (parts == null) {
        next.add(stroke);
        continue;
      }
      changed = true;
      var n = 2;
      for (var i = 0; i < parts.length; i++) {
        var id = stroke.id;
        if (i > 0) {
          do {
            id = '${stroke.id}-${n++}';
          } while (!used.add(id));
        }
        next.add(stroke.withPoints(parts[i], id: id));
      }
    }
    return changed ? copyWith(strokes: next) : this;
  }

  /// [ids] and everything that shares a group with one of them.
  Set<String> withGroupMembers(Set<String> ids) {
    final groups = {
      for (final c in cards)
        if (ids.contains(c.id)) ?c.group,
      for (final s in strokes)
        if (ids.contains(s.id)) ?s.group,
    };
    return {
      ...ids,
      for (final c in cards)
        if (groups.contains(c.group)) c.id,
      for (final s in strokes)
        if (groups.contains(s.group)) s.id,
    };
  }

  /// [ids] without the locked cards and strokes.
  Set<String> unlockedItems(Set<String> ids) => {...ids}
    ..removeAll([
      for (final c in cards)
        if (c.locked) c.id,
      for (final s in strokes)
        if (s.locked) s.id,
    ]);

  /// Makes one group of the cards and strokes in [ids] and of the groups they
  /// are already in. Fewer than two things make no group. A locked thing
  /// stays as it is: in its group or in none.
  Board groupItems(Set<String> ids) {
    final members = unlockedItems(withGroupMembers(ids));
    final found =
        cards.where((c) => members.contains(c.id)).length +
        strokes.where((s) => members.contains(s.id)).length;
    if (found < 2) return this;
    final used = {
      for (final c in cards) c.group,
      for (final s in strokes) s.group,
    };
    var n = 1;
    while (used.contains('g$n')) {
      n++;
    }
    return _setGroup(members, 'g$n');
  }

  /// Dissolves every group that has one of [ids]. A locked thing keeps its
  /// group.
  Board ungroupItems(Set<String> ids) {
    final members = unlockedItems(withGroupMembers(ids));
    final grouped =
        cards.any((c) => members.contains(c.id) && c.group != null) ||
        strokes.any((s) => members.contains(s.id) && s.group != null);
    return grouped ? _setGroup(members, null) : this;
  }

  Board _setGroup(Set<String> ids, String? group) => copyWith(
    cards: [
      for (final c in cards)
        if (ids.contains(c.id)) c.withGroup(group) else c,
    ],
    strokes: [
      for (final s in strokes)
        if (ids.contains(s.id)) s.withGroup(group) else s,
    ],
    schema: 2,
  );

  Board setLocked(Set<String> ids, bool locked) => copyWith(
    cards: [
      for (final c in cards)
        if (ids.contains(c.id)) c.withLocked(locked) else c,
    ],
    strokes: [
      for (final s in strokes)
        if (ids.contains(s.id)) s.withLocked(locked) else s,
    ],
    schema: 2,
  );
}
