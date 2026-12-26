import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:anthorum_core/anthorum_core.dart';

import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum_ui/graph.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'widgets/graph_svg.dart';

/// The claims of the notes in [shown] as a Mermaid or GraphML file (GF.6).
Future<Uint8List> graphClaimsFile(
  VaultStorage storage,
  VaultIndex index,
  NoteGraph shown,
  String format,
) async {
  final ids = {
    for (final node in shown.nodes)
      if (index.notesByPath[node.path] case final note?)
        note.id.isEmpty ? note.path : note.id,
  };
  final claims = [
    for (final c in await allClaims(storage, index))
      if (ids.contains(c.s) || ids.contains(c.o)) c,
  ];
  return utf8.encode(exportClaims(claims, format: format));
}

/// The graph as drawn: its layout, lens colours, edge colours and dashes.
/// Light colours, since an SVG lands on white paper.
String graphSvg(
  NoteGraph graph,
  Map<String, Offset> positions, {
  required AtlasLens lens,
  CommunityMap? communities,
}) {
  final scheme = anthorumColorScheme(Brightness.light);
  String hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
  return graphToSvg(
    nodes: [
      for (final node in graph.nodes)
        if (positions[node.path] case final point?)
          SvgGraphNode(
            id: node.path,
            label: node.title,
            x: point.dx,
            y: point.dy,
            radius: node.kind == GraphNodeKind.note ? 12 : 22,
            fill: hex(
              lensColor(node, lens, scheme, communities: communities) ??
                  scheme.secondaryContainer,
            ),
          ),
    ],
    edges: [
      for (final edge in graph.edges)
        SvgGraphEdge(
          from: edge.from,
          to: edge.to,
          stroke: hex(edgeColor(edge.kind, Brightness.light)),
          dashed:
              edge.kind == GraphEdgeKind.citation ||
              edge.status == KnowledgeStatus.proposed,
        ),
    ],
  );
}
