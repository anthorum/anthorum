import 'dart:math' as math;

class SvgGraphNode {
  const SvgGraphNode({
    required this.id,
    required this.label,
    required this.x,
    required this.y,
    this.fill = '#4f46e5',
    this.radius = 18,
  });
  final String id;
  final String label;
  final double x;
  final double y;

  /// `#rrggbb`.
  final String fill;
  final double radius;
}

class SvgGraphEdge {
  const SvgGraphEdge({
    required this.from,
    required this.to,
    this.stroke = '#888',
    this.dashed = false,
  });
  final String from;
  final String to;

  /// `#rrggbb`.
  final String stroke;
  final bool dashed;
}

String graphToSvg({
  required Iterable<SvgGraphNode> nodes,
  required Iterable<SvgGraphEdge> edges,
}) {
  final orderedNodes = nodes.toList()..sort((a, b) => a.id.compareTo(b.id));
  final orderedEdges = edges.toList()
    ..sort(
      (a, b) => '${a.from}\u0000${a.to}'.compareTo('${b.from}\u0000${b.to}'),
    );
  final byId = {for (final node in orderedNodes) node.id: node};
  // The positions are the on-screen layout: frame them, with room for labels
  // on the right.
  var minX = 0.0, minY = 0.0, maxX = 1000.0, maxY = 1000.0;
  if (orderedNodes.isNotEmpty) {
    minX = orderedNodes.map((n) => n.x - n.radius).reduce(math.min) - 20;
    minY = orderedNodes.map((n) => n.y - n.radius).reduce(math.min) - 20;
    maxX = orderedNodes.map((n) => n.x + n.radius).reduce(math.max) + 200;
    maxY = orderedNodes.map((n) => n.y + n.radius).reduce(math.max) + 20;
  }
  final out = StringBuffer(
    '<svg xmlns="http://www.w3.org/2000/svg" '
    'viewBox="$minX $minY ${maxX - minX} ${maxY - minY}">',
  );
  for (final edge in orderedEdges) {
    final from = byId[edge.from], to = byId[edge.to];
    if (from == null || to == null) continue;
    out.write(
      '<line x1="${from.x}" y1="${from.y}" x2="${to.x}" y2="${to.y}" '
      'stroke="${edge.stroke}"${edge.dashed ? ' stroke-dasharray="6 4"' : ''}/>',
    );
  }
  for (final node in orderedNodes) {
    out.write(
      '<circle cx="${node.x}" cy="${node.y}" r="${node.radius}" '
      'fill="${node.fill}"/>',
    );
    out.write(
      '<text x="${node.x + node.radius + 4}" y="${node.y + 5}">'
      '${_escape(node.label)}</text>',
    );
  }
  return '${out.toString()}</svg>';
}

String _escape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
