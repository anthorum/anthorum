import 'dart:math';

import 'board.dart';

enum BoardAlign { left, centre, right, top, middle, bottom }

/// Arranges the cards named by `ids`. A card with `locked: true` is never
/// moved, resized or reordered, and does not count towards the bounds.
extension BoardArrange on Board {
  /// Lines the cards up on an edge or the middle of the box around them.
  Board alignCards(Set<String> ids, BoardAlign align) {
    final picked = _movable(ids);
    if (picked.length < 2) return this;
    final left = picked.map((c) => c.x).reduce(min);
    final top = picked.map((c) => c.y).reduce(min);
    final right = picked.map((c) => c.x + c.w).reduce(max);
    final bottom = picked.map((c) => c.y + c.h).reduce(max);
    return _replace([
      for (final c in picked)
        switch (align) {
          BoardAlign.left => c.copyWith(x: left),
          BoardAlign.centre => c.copyWith(x: _whole((left + right - c.w) / 2)),
          BoardAlign.right => c.copyWith(x: right - c.w),
          BoardAlign.top => c.copyWith(y: top),
          BoardAlign.middle => c.copyWith(y: _whole((top + bottom - c.h) / 2)),
          BoardAlign.bottom => c.copyWith(y: bottom - c.h),
        },
    ]);
  }

  /// Makes the gaps equal across, or down when [down]. The first and last card
  /// (by their centres) stay. Needs three cards.
  Board distributeCards(Set<String> ids, {bool down = false}) {
    num start(BoardCard c) => down ? c.y : c.x;
    num size(BoardCard c) => down ? c.h : c.w;
    num centre(BoardCard c) => start(c) + size(c) / 2;
    final picked = _movable(ids)
      ..sort((a, b) => centre(a).compareTo(centre(b)));
    if (picked.length < 3) return this;
    final span = start(picked.last) + size(picked.last) - start(picked.first);
    final used = picked.fold<num>(0, (sum, c) => sum + size(c));
    final gap = (span - used) / (picked.length - 1);
    var at = start(picked.first) + size(picked.first) + gap;
    final moved = <BoardCard>[];
    for (final c in picked.sublist(1, picked.length - 1)) {
      final to = _whole(at);
      moved.add(down ? c.copyWith(y: to) : c.copyWith(x: to));
      at += size(c) + gap;
    }
    return _replace(moved);
  }

  /// Gives the cards the width and/or height of the largest of them.
  Board sameSizeCards(
    Set<String> ids, {
    bool width = true,
    bool height = true,
  }) {
    final picked = _movable(ids);
    if (picked.length < 2) return this;
    final w = picked.map((c) => c.w).reduce(max);
    final h = picked.map((c) => c.h).reduce(max);
    return _replace([
      for (final c in picked)
        c.copyWith(w: width ? w : null, h: height ? h : null),
    ]);
  }

  /// Packs the cards into rows, in reading order, about as wide as tall,
  /// starting at the top left corner of the box around them.
  Board tidyCards(Set<String> ids, {num gap = 16}) {
    final picked = _movable(ids)
      ..sort((a, b) => a.y != b.y ? a.y.compareTo(b.y) : a.x.compareTo(b.x));
    if (picked.length < 2) return this;
    final left = picked.map((c) => c.x).reduce(min);
    var x = left;
    var y = picked.first.y;
    num rowHeight = 0;
    final area = picked.fold<num>(
      0,
      (sum, c) => sum + (c.w + gap) * (c.h + gap),
    );
    final rowWidth = max(picked.map((c) => c.w).reduce(max), sqrt(area));
    final moved = <BoardCard>[];
    for (final c in picked) {
      if (x > left && x + c.w - left > rowWidth) {
        x = left;
        y += rowHeight + gap;
        rowHeight = 0;
      }
      moved.add(c.copyWith(x: x, y: y));
      x += c.w + gap;
      rowHeight = max(rowHeight, c.h);
    }
    return _replace(moved);
  }

  /// Puts the cards one after another with a fixed [gap], across or [down].
  /// The first stays; the other axis is left alone.
  Board stackCards(Set<String> ids, {bool down = false, num gap = 16}) {
    final picked = _movable(ids)
      ..sort((a, b) => down ? a.y.compareTo(b.y) : a.x.compareTo(b.x));
    if (picked.length < 2) return this;
    var at = down ? picked.first.y : picked.first.x;
    final moved = <BoardCard>[];
    for (final c in picked) {
      moved.add(down ? c.copyWith(y: at) : c.copyWith(x: at));
      at += (down ? c.h : c.w) + gap;
    }
    return _replace(moved);
  }

  /// Draws the cards over all others, keeping their own order.
  Board bringToFront(Set<String> ids) {
    final picked = _movable(ids);
    return _withCards([
      for (final c in cards)
        if (!picked.contains(c)) c,
      ...picked,
    ]);
  }

  /// Draws the cards under all others, keeping their own order.
  Board sendToBack(Set<String> ids) {
    final picked = _movable(ids);
    return _withCards([
      ...picked,
      for (final c in cards)
        if (!picked.contains(c)) c,
    ]);
  }

  List<BoardCard> _movable(Set<String> ids) => [
    for (final c in cards)
      if (ids.contains(c.id) && !c.locked) c,
  ];

  Board _replace(List<BoardCard> moved) {
    final byId = {for (final c in moved) c.id: c};
    return _withCards([for (final c in cards) byId[c.id] ?? c]);
  }

  Board _withCards(List<BoardCard> next) => Board(
    id: id,
    title: title,
    layout: layout,
    scopeEntity: scopeEntity,
    scopeExtra: scopeExtra,
    columns: columns,
    order: order,
    extra: extra,
    schema: schema,
    cards: next,
    frames: frames,
    edges: edges,
    viewport: viewport,
  );
}

num _whole(num v) => v == v.roundToDouble() ? v.round() : v;
