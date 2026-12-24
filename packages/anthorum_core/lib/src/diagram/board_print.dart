import '../board.dart';
import '../board_ink.dart';
import 'edge_style.dart';

Map<String, Object?> diagramNode(
  BoardCard card, {
  required String Function(String ref) titleOf,
  String Function(String ref)? bodyOf,
}) {
  final ref = card.ref;
  final rows = card.extra['rows'];
  final sections = card.extra['sections'];
  final shape = switch (card.type) {
    // A text card is boxed on the canvas, so it prints boxed (W64.40b); `text` stays a package shape.
    'record' || 'person' || 'point' => card.type,
    // A name beside a Gantt bar is words only.
    'text' when card.extra['plain'] == true => 'text',
    _ => 'card',
  };
  // A picture that cannot be printed shows its name, never its file's path.
  final name = card.extra['name'];
  final picture = name is String && name.trim().isNotEmpty
      ? name.trim()
      : 'Picture';
  return {
    'id': card.id,
    'x': card.x,
    'y': card.y,
    'w': shape == 'point' ? 0 : card.w,
    'h': shape == 'point' ? 0 : card.h,
    'shape': shape,
    'title': ref != null && card.type == 'asset'
        ? picture
        : ref != null &&
              const {'note', 'entity', 'task', 'person'}.contains(card.type)
        ? titleOf(ref)
        : card.text ?? '',
    'body': ref != null && bodyOf != null ? bodyOf(ref) : '',
    'rows': rows is List ? rows.whereType<String>().toList() : <String>[],
    'sections': sections is List ? sections.whereType<int>().toList() : <int>[],
    'color': card.color,
    'frame': card.frame,
    'outline': ?cardShape(card),
    'stroke': ?card.extra['stroke'],
    'stroke-width': ?card.extra['strokeWidth'],
    if (card.type == 'person') ...{
      'lines': ?card.extra['lines'],
      'sex': ?card.extra['sex'],
      'adopted': ?card.extra['adopted'],
    },
  };
}

Map<String, Object?> diagramEdge(
  BoardEdge edge, {
  BoardCard? from,
  BoardCard? to,
}) {
  final style = edgeStyleOf(edge);
  final via = from == null || to == null
      ? const <(double, double)>[]
      : edgeViaPoints(
          edge,
          from.x.toDouble(),
          from.y.toDouble(),
          to.x.toDouble(),
          to.y.toDouble(),
        );
  return {
    'from': edge.from,
    'to': edge.to,
    'label': edge.label,
    'head': style.head,
    'tail': style.tail,
    'style': style.style,
    'sign': ?edge.extra['sign'],
    if (via.isNotEmpty)
      'via': [
        for (final (x, y) in via) [x, y],
      ],
    if (edgeLabelAt(edge) != 0.5) 'label-at': edgeLabelAt(edge),
  };
}

/// A line across the board for every year card of a family tree drawn by
/// birth year; every 50 years a stronger one.
List<Map<String, Object?>> _yearGuides(Board board) {
  final years = [
    for (final c in board.cards)
      if (c.extra['role'] == 'year') c,
  ];
  if (years.isEmpty) return const [];
  final alongX = years.first.extra['axis'] == 'x';
  var lo = double.infinity, hi = double.negativeInfinity;
  for (final c in board.cards) {
    final from = (alongX ? c.y : c.x).toDouble();
    final to = from + (alongX ? c.h : c.w);
    if (from < lo) lo = from;
    if (to > hi) hi = to;
  }
  return [
    for (final c in years)
      {
        'x1': alongX ? c.x : lo,
        'y1': alongX ? lo : c.y,
        'x2': alongX ? c.x : hi,
        'y2': alongX ? hi : c.y,
        'strong': (int.tryParse(c.text ?? '') ?? 1) % 50 == 0,
      },
  ];
}

Map<String, Object?> _diagramStroke(BoardStroke stroke) {
  final xs = [for (final p in stroke.points) p.x];
  final ys = [for (final p in stroke.points) p.y];
  final half = stroke.width / 2;
  final left = xs.reduce((a, b) => a < b ? a : b) - half;
  final top = ys.reduce((a, b) => a < b ? a : b) - half;
  final highlight = stroke.tool == 'highlighter';
  final color = stroke.color;
  return {
    'x': left,
    'y': top,
    'w': xs.reduce((a, b) => a > b ? a : b) + half - left,
    'h': ys.reduce((a, b) => a > b ? a : b) + half - top,
    'points': [
      for (final p in stroke.points) [p.x, p.y],
    ],
    'width': stroke.width,
    'color': color != null && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(color)
        ? color
        : (highlight ? '#fbc02d' : '#141414'),
    'highlight': highlight,
    'dash': stroke.dash,
  };
}

Map<String, Object?> boardDiagramData(
  Board board, {
  required String Function(String ref) titleOf,
  String Function(String ref)? bodyOf,
}) {
  final cards = {for (final card in board.cards) card.id: card};
  return {
    'title': board.title,
    if (_yearGuides(board) case final guides when guides.isNotEmpty)
      'guides': guides,
    'nodes': [
      for (final card in board.cards)
        diagramNode(card, titleOf: titleOf, bodyOf: bodyOf),
    ],
    'edges': [
      // Labelled lines last: no other line is printed over a label.
      for (final edge in [
        ...board.edges.where((e) => e.label.isEmpty),
        ...board.edges.where((e) => e.label.isNotEmpty),
      ])
        if (cards[edge.from] case final from?)
          if (cards[edge.to] case final to?)
            diagramEdge(edge, from: from, to: to),
    ],
    // Pen strokes, each with its box for the page's bounds.
    if (board.strokes.any((s) => s.points.isNotEmpty))
      'strokes': [
        for (final stroke in board.strokes)
          if (stroke.points.isNotEmpty) _diagramStroke(stroke),
      ],
    'frames': [
      for (final frame in board.frames)
        {
          'id': frame.id,
          'title': frame.title,
          'x': frame.x,
          'y': frame.y,
          'w': frame.w,
          'h': frame.h,
        },
    ],
  };
}
