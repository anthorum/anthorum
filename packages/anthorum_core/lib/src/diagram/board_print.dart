import '../board.dart';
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
  return {
    'id': card.id,
    'x': card.x,
    'y': card.y,
    'w': shape == 'point' ? 0 : card.w,
    'h': shape == 'point' ? 0 : card.h,
    'shape': shape,
    'title':
        ref != null &&
            const {
              'note',
              'entity',
              'task',
              'asset',
              'person',
            }.contains(card.type)
        ? titleOf(ref)
        : card.text ?? '',
    'body': ref != null && bodyOf != null ? bodyOf(ref) : '',
    'rows': rows is List ? rows.whereType<String>().toList() : <String>[],
    'sections': sections is List ? sections.whereType<int>().toList() : <int>[],
    'color': card.color,
    'frame': card.frame,
    'outline': ?cardShape(card),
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
