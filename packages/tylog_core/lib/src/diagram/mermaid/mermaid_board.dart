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
    sizes[node.id] = (
      (width > minWidth ? width : minWidth).toDouble(),
      (height > minHeight ? height : minHeight).toDouble(),
    );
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
              : const {},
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
