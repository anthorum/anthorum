import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

import '../support/cli.dart';

Claim _c(String s, String r, String o, String sure, {List<String>? maybe}) =>
    Claim(
      s: s,
      r: r,
      o: o,
      src: ClaimSource(id: s),
      by: 'human',
      sure: sure,
      why: sure == 'extracted' ? null : 'test',
      maybe: maybe,
      at: '2026-12-21',
    );

void main() {
  final claims = [
    _c('a', 'links_to', 'b', 'extracted'),
    _c('b', 'links_to', 'c', 'extracted'),
    _c('c', 'links_to', 'd', 'extracted'),
    _c('a', 'part_of', '?Lab "R&D" <1>', 'inferred'),
    _c('a', 'links_to', '?x', 'ambiguous', maybe: ['x1', 'x2']),
    _c('b', 'mentions', 'z', 'held'),
  ];

  test('Mermaid: solid extracted, dashed inferred, unsure only when asked', () {
    final text = exportClaims(claims, format: 'mermaid');
    expect(text, startsWith('graph LR\n'));
    expect(text, contains('-->|"links_to"|'));
    expect(text, contains('-.->|"part_of"|'));
    expect(text, contains('["?Lab #quot;R&D#quot; #lt;1#gt;"]'));
    expect(text, isNot(contains('"x1"')));
    expect(text, isNot(contains('"z"')));
    final unsure = exportClaims(claims, format: 'mermaid', unsure: true);
    expect(unsure, allOf(contains('"x1"'), contains('"x2"'), contains('"z"')));
    expect(exportClaims(claims.reversed.toList(), format: 'mermaid'), text);
  });

  test('GraphML: valid escaped XML with a style per edge', () {
    final text = exportClaims(claims, format: 'graphml');
    expect(text, contains('&quot;R&amp;D&quot; &lt;1&gt;'));
    expect('<data key="style">solid</data>'.allMatches(text).length, 3);
    expect('<data key="style">dashed</data>'.allMatches(text).length, 1);
    expect(text, isNot(contains('<data key="sure">held</data>')));
    expect(
      exportClaims(claims, format: 'graphml', unsure: true),
      contains('<data key="sure">held</data>'),
    );
    expect(() => exportClaims(claims, format: 'dot'), throwsArgumentError);
  });

  test('claimsAround keeps the claims within depth hops', () {
    expect(claimsAround(claims, 'c').map((c) => '${c.s}>${c.o}'), [
      'b>c',
      'c>d',
    ]);
    expect(claimsAround(claims, 'c', depth: 2).map((c) => '${c.s}>${c.o}'), [
      'a>b',
      'b>c',
      'c>d',
      'b>z',
    ]);
  });

  test('CLI graph export and MCP explore format', () async {
    final temp = await Directory.systemTemp.createTemp('graph_export_');
    addTearDown(() => temp.delete(recursive: true));
    final storage = LocalVaultStorage(temp);
    await storage.writeText('.anthorum/settings.json', '{"version":5}');
    await storage.writeText(
      'notes/a.typ',
      '#show: tylog.note.with(id: "a", title: "A")\n[[b]]\n',
    );
    await storage.writeText(
      'notes/b.typ',
      '#show: tylog.note.with(id: "b", title: "B")\n',
    );
    await storage.writeBytes(
      AnthorumVaultPaths.index,
      encodeVaultIndexBytes(await scanVaultStorage(storage)),
    );
    Future<ProcessResult> cli(List<String> args) =>
        Process.run(Platform.resolvedExecutable, [cliFile, ...args]);
    final out = await cli([
      'graph',
      'export',
      temp.path,
      '--format',
      'graphml',
      '--about',
      'a',
    ]);
    expect(out.exitCode, 0, reason: '${out.stderr}');
    expect(out.stdout, contains('<data key="relation">links_to</data>'));
    final bad = await cli(['graph', 'export', temp.path, '--format', 'dot']);
    expect(bad.exitCode, isNot(0));
    final call = await cli([
      'call',
      temp.path,
      'explore',
      jsonEncode({'what': 'A', 'format': 'mermaid'}),
    ]);
    expect(call.exitCode, 0, reason: '${call.stderr}');
    expect(call.stdout, contains('graph LR'));
    final badCall = await cli([
      'call',
      temp.path,
      'explore',
      jsonEncode({'what': 'A', 'format': 'png'}),
    ]);
    expect(badCall.exitCode, 1);
  });
}
