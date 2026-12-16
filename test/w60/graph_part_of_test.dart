import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/graph.dart';
import 'package:anthorum/widgets/constants.dart';

double _linearize(double channel) => channel <= 0.03928
    ? channel / 12.92
    : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();

double _luminance(Color color) =>
    0.2126 * _linearize(color.r) +
    0.7152 * _linearize(color.g) +
    0.0722 * _linearize(color.b);

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  test('partOf is appended after the existing seven edge kinds', () {
    expect(GraphEdgeKind.values.last, GraphEdgeKind.partOf);
    expect(
      GraphEdgeKind.values
          .take(7)
          .map((kind) => kind.name)
          .toList(),
      ['link', 'citation', 'tag', 'read', 'finished', 'added', 'cooccurs'],
    );
  });

  for (final brightness in Brightness.values) {
    test('partOf color is distinct and contrasts on $brightness', () {
      final color = edgeColor(GraphEdgeKind.partOf, brightness);
      for (final kind in GraphEdgeKind.values.where(
        (kind) => kind != GraphEdgeKind.partOf,
      )) {
        expect(color, isNot(edgeColor(kind, brightness)), reason: '$kind');
      }
      expect(
        _contrast(color, anthorumColorScheme(brightness).surface),
        greaterThanOrEqualTo(3),
      );
    });
  }

  testWidgets('Part of legend entry is shown, toggles, and hides when absent', (
    tester,
  ) async {
    GraphEdgeKind? toggled;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GraphLegend(
            presentKinds: {GraphEdgeKind.partOf},
            visibleKinds: {GraphEdgeKind.partOf},
            onToggle: (kind) => toggled = kind,
          ),
        ),
      ),
    );
    expect(find.text('Part of'), findsOneWidget);
    await tester.tap(find.text('Part of'));
    expect(toggled, GraphEdgeKind.partOf);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: GraphLegend(
            presentKinds: {},
            visibleKinds: {},
            onToggle: _ignoreToggle,
          ),
        ),
      ),
    );
    expect(find.text('Part of'), findsNothing);
  });

  test('partOf connection reason follows child-to-parent direction', () {
    const graph = NoteGraph(
      nodes: [
        GraphNode(path: 'bench.typ', title: 'Bench'),
        GraphNode(path: 'lab.typ', title: 'Lab'),
      ],
      edges: [
        GraphEdge(from: 'bench.typ', to: 'lab.typ', kind: GraphEdgeKind.partOf),
      ],
    );
    expect(
      connectionReason(graph, 'bench.typ', 'lab.typ'),
      'It contains this note',
    );
    expect(
      connectionReason(graph, 'lab.typ', 'bench.typ'),
      'This note contains it',
    );
  });
}

void _ignoreToggle(GraphEdgeKind _) {}
