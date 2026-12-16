import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/retrieval/graph_svg.dart';

void main() {
  test('SVG graph export is deterministic and escapes labels', () {
    final svg = graphToSvg(
      nodes: const [
        SvgGraphNode(id: 'b', label: 'B & <x>', x: 100, y: 100),
        SvgGraphNode(id: 'a', label: 'A', x: 10, y: 10),
      ],
      edges: const [SvgGraphEdge(from: 'a', to: 'b')],
    );
    expect(svg, startsWith('<svg'));
    expect(svg, contains('B &amp; &lt;x&gt;'));
    expect(svg, contains('<line'));
  });

  test('SVG keeps edge colour and dash, frames the layout', () {
    final svg = graphToSvg(
      nodes: const [
        SvgGraphNode(id: 'a', label: 'A', x: 2000, y: 3000, fill: '#123456'),
        SvgGraphNode(id: 'b', label: 'B', x: 2400, y: 3100),
      ],
      edges: const [
        SvgGraphEdge(from: 'a', to: 'b', stroke: '#5c6bc0', dashed: true),
      ],
    );
    expect(svg, contains('stroke="#5c6bc0" stroke-dasharray="6 4"'));
    expect(svg, contains('fill="#123456"'));
    expect(svg, contains('viewBox="1962.0 2962.0'));
  });
}
