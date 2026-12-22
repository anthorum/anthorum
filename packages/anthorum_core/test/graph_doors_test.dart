import 'dart:io';

import 'package:test/test.dart';

// This table grows with every core graph function (docs/graph-format.md section 7).
const List<({String function, String cli, String? mcp})> doors = [
  (function: 'checkClaims', cli: 'graph check', mcp: null),
  // Repo map claims are written whenever `repo-map` saves into a vault.
  (function: 'writeRepoMapClaims', cli: 'repo-map', mcp: null),
  (function: 'repoMapFreshness', cli: 'repo-map', mcp: 'repo_map'),
  // No MCP tool until `explore` (GF.4).
  (function: 'allClaims', cli: 'graph claims', mcp: null),
  (function: 'exploreGraph', cli: 'explore', mcp: 'explore'),
  // FAST.10: reads a checkout, so no MCP tool.
  (function: 'testsReaching', cli: 'explore', mcp: null),
  // GF.4b: agents propose decisions; recall answers as of a day.
  (function: 'checkFactProposal', cli: 'facts propose', mcp: 'remember'),
  (function: 'factIsMemoryOn', cli: 'recall', mcp: 'recall'),
  // GF.6: exports; MCP through explore's `format` (no new tool).
  (function: 'exportClaims', cli: 'graph export', mcp: 'explore'),
];

void main() {
  final root = Directory.current;
  final cli = File('${root.path}/bin/anthorum.dart').readAsStringSync();
  final mcp = File('${root.path}/bin/mcp.dart').readAsStringSync();
  final core = Directory('${root.path}/lib/src');
  final coreText = core
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .map((f) => f.readAsStringSync())
      .join('\n');

  for (final door in doors) {
    test('${door.function} is exposed through ${door.cli}', () {
      final command = door.cli.split(' ').first;
      expect(cli, contains("'$command' =>"));
      expect(cli, contains('anthorum ${door.cli}'));
      expect(coreText, contains('${door.function}('));
      if (door.mcp case final String name) expect(mcp, contains("'$name'"));
    });
  }
}
