import '../../board.dart';
import '../layers_layout.dart';
import '../edge_style.dart';
import 'flowchart.dart';

Board mermaidBoard(
  MermaidDiagram diagram, {
  String id = 'mermaid',
  String title = 'Mermaid',
}) {
  final isEr = diagram.kind == 'er';
  final sizes = <String, (double, double)>{};
  for (final node in diagram.nodes) {
    final rows = diagram.members[node.id] ?? const <String>[];
    final longest = rows.fold<int>(
      0,
      (n, row) => row.length > n ? row.length : n,
    );
    final width = isEr ? 8 * longest + 24 : 9 * node.label.length + 24;
    final height = isEr ? 28 + 20 * rows.length : 56;
    final minWidth = isEr ? 160 : 120;
    final minHeight = isEr ? 48 : 56;
    var w = (width > minWidth ? width : minWidth).toDouble();
    var h = (height > minHeight ? height : minHeight).toDouble();
    // A diamond needs room for its label in the middle half.
    if (!isEr && node.shape == 'diamond') {
      w = (w * 1.6).roundToDouble();
      h = 80;
    } else if (!isEr && node.shape == 'circle') {
      w = w < 96 ? 96 : w;
      h = w > 120 ? 72 : w * 0.75;
    }
    sizes[node.id] = (w, h);
  }
  final layout = layoutLayersRouted(
    diagram.nodes.map((node) => node.id).toList(),
    diagram.edges.map((edge) => (edge.from, edge.to)).toList(),
    sizes,
    horizontal: diagram.direction == 'LR' || diagram.direction == 'RL',
    reverse: diagram.direction == 'BT' || diagram.direction == 'RL',
  );
  final positions = layout.positions;
  return Board(
    id: id,
    title: title,
    layout: 'free',
    cards: [
      for (final node in diagram.nodes)
        BoardCard(
          id: node.id,
          type: isEr ? 'record' : 'note',
          text: node.label,
          x: positions[node.id]!.x,
          y: positions[node.id]!.y,
          w: sizes[node.id]!.$1,
          h: sizes[node.id]!.$2,
          extra: isEr
              ? {'rows': diagram.members[node.id] ?? <String>[], 'sections': []}
              : {
                  if (const {
                    'diamond',
                    'stadium',
                    'circle',
                    'round',
                  }.contains(node.shape))
                    'shape': node.shape,
                },
        ),
    ],
    edges: [
      for (var i = 0; i < diagram.edges.length; i++)
        BoardEdge(
          id: 'e$i',
          from: diagram.edges[i].from,
          to: diagram.edges[i].to,
          label: diagram.edges[i].label,
          extra: {
            'head': diagram.edges[i].head,
            'tail': diagram.edges[i].tail,
            'style': diagram.edges[i].style,
            // The two arrows of a loop: labels toward each one's start.
            if (diagram.edges.any(
              (t) =>
                  t.from == diagram.edges[i].to &&
                  t.to == diagram.edges[i].from,
            ))
              'labelAt': 0.3,
            if (layout.via[i] case final via?)
              ...edgeVia(
                via,
                positions[diagram.edges[i].from]!,
                positions[diagram.edges[i].to]!,
              ),
          },
        ),
    ],
  );
}
