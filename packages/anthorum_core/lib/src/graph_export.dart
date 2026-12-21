// Graph claims as Mermaid or GraphML (graph format GF.6, RM-OA.3).

import 'graph_claims.dart';

/// Formats [exportClaims] writes.
const graphExportFormats = ['mermaid', 'graphml'];

/// The claims within [depth] hops of node [id], either direction.
List<Claim> claimsAround(List<Claim> claims, String id, {int depth = 1}) {
  final touching = <String, List<Claim>>{};
  for (final c in claims) {
    (touching[c.s] ??= []).add(c);
    if (c.o != c.s) (touching[c.o] ??= []).add(c);
  }
  final seen = <String>{id};
  final kept = <Claim>{};
  var frontier = {id};
  for (var hop = 0; hop < depth && frontier.isNotEmpty; hop++) {
    final next = <String>{};
    for (final node in frontier) {
      for (final c in touching[node] ?? const <Claim>[]) {
        if (!kept.add(c)) continue;
        for (final other in [c.s, c.o]) {
          if (seen.add(other)) next.add(other);
        }
      }
    }
    frontier = next;
  }
  return [
    for (final c in claims)
      if (kept.contains(c)) c,
  ];
}

/// [claims] as a Mermaid flowchart or GraphML document ([format] one of
/// [graphExportFormats]). `extracted` edges are solid, `inferred` dashed;
/// `ambiguous` and `held` claims are left out unless [unsure], then dashed,
/// an ambiguous claim's `maybe` targets drawn as dashed edges too. Nodes and
/// edges are sorted, so the same claims give the same bytes.
String exportClaims(
  List<Claim> claims, {
  required String format,
  bool unsure = false,
}) {
  if (!graphExportFormats.contains(format)) {
    throw ArgumentError.value(format, 'format', 'mermaid or graphml');
  }
  final edges = <({String s, String r, String o, String sure, String by})>{};
  for (final c in claims) {
    final shaky = c.sure == 'ambiguous' || c.sure == 'held';
    if (shaky && !unsure) continue;
    edges.add((s: c.s, r: c.r, o: c.o, sure: c.sure, by: c.by));
    if (c.sure == 'ambiguous') {
      for (final m in c.maybe ?? const <String>[]) {
        edges.add((s: c.s, r: c.r, o: m, sure: c.sure, by: c.by));
      }
    }
  }
  final sorted = edges.toList()
    ..sort((a, b) {
      for (final (x, y) in [
        (a.s, b.s),
        (a.r, b.r),
        (a.o, b.o),
        (a.sure, b.sure),
        (a.by, b.by),
      ]) {
        final c = x.compareTo(y);
        if (c != 0) return c;
      }
      return 0;
    });
  final nodes = {
    for (final e in sorted) ...[e.s, e.o],
  }.toList()..sort();
  final key = {for (var i = 0; i < nodes.length; i++) nodes[i]: 'n$i'};
  bool dashed(String sure) => sure != 'extracted';
  if (format == 'mermaid') {
    String label(String text) =>
        '"${text.replaceAll('"', '#quot;').replaceAll('<', '#lt;').replaceAll('>', '#gt;')}"';
    return [
      'graph LR',
      for (final n in nodes) '  ${key[n]}[${label(n)}]',
      for (final e in sorted)
        '  ${key[e.s]} ${dashed(e.sure) ? '-.->' : '-->'}|${label(e.r)}| ${key[e.o]}',
      '',
    ].join('\n');
  }
  String xml(String text) => text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
  return [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<graphml xmlns="http://graphml.graphdrawing.org/xmlns">',
    '  <key id="label" for="node" attr.name="label" attr.type="string"/>',
    for (final k in ['relation', 'sure', 'by', 'style'])
      '  <key id="$k" for="edge" attr.name="$k" attr.type="string"/>',
    '  <graph id="claims" edgedefault="directed">',
    for (final n in nodes)
      '    <node id="${key[n]}"><data key="label">${xml(n)}</data></node>',
    for (var i = 0; i < sorted.length; i++)
      '    <edge id="e$i" source="${key[sorted[i].s]}" target="${key[sorted[i].o]}">'
          '<data key="relation">${xml(sorted[i].r)}</data>'
          '<data key="sure">${xml(sorted[i].sure)}</data>'
          '<data key="by">${xml(sorted[i].by)}</data>'
          '<data key="style">${dashed(sorted[i].sure) ? 'dashed' : 'solid'}</data>'
          '</edge>',
    '  </graph>',
    '</graphml>',
    '',
  ].join('\n');
}
