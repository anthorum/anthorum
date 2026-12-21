import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';

void main(List<String> args) async {
  if (args.length < 3) {
    stderr.writeln(
      'Usage: call_edges_parity.dart <repo> <gold.json> <subdir>...',
    );
    exitCode = 64;
    return;
  }
  const prefix = 'me/repo:';
  final gold =
      jsonDecode(File(args[1]).readAsStringSync()) as Map<String, dynamic>;
  final dirs = args
      .skip(2)
      .map((s) => s.replaceAll(RegExp(r'/+$'), ''))
      .toList();
  bool included(String p) => dirs.any((d) => p == d || p.startsWith('$d/'));
  final watch = Stopwatch()..start();
  final (files, skipped) = await readRepoDirectory(Directory(args[0]));
  final map = buildRepoMap(files, repo: 'me/repo', skipped: skipped);
  watch.stop();
  final calls = repoMapClaims(map, at: 'x')
      .where(
        (c) =>
            c.r == 'calls' &&
            c.src.id.startsWith(prefix) &&
            included(c.src.id.substring(prefix.length)),
      )
      .toList();
  String key(Claim c) =>
      '${c.s.substring(prefix.length).replaceFirst('#', '|')}|${c.o.substring(prefix.length).replaceFirst('#', '|')}';
  final edges = <String, Map<String, dynamic>>{};
  for (final raw in gold['edges'] as List) {
    final e = raw as Map<String, dynamic>;
    // Rules 5 maps top-level variables, so their calls are ours to find.
    final from = (e['from'] as String).replaceFirst('var:', '');
    final k = '${e['file']}|$from|${e['toFile']}|${e['to']}';
    edges.putIfAbsent(k, () => e);
  }
  final vars = edges.values
      .where((e) => (e['from'] as String).startsWith('var:'))
      .length;
  final eligible = Map.of(edges);
  final defs = {
    for (final f in map.files) f.path: f.defs.map((d) => d.name).toSet(),
  };
  final sites = gold['sites'] as Map<String, dynamic>;
  final counts = <String, int>{};
  for (final c in calls) {
    counts[c.sure] = (counts[c.sure] ?? 0) + 1;
  }
  final sureNames = counts.keys.toList()..sort();
  print('Map build: ${watch.elapsedMilliseconds} ms');
  print('Calls by sure: ${sureNames.map((s) => '$s=${counts[s]}').join(', ')}');
  final ambiguous = calls.where((c) => c.sure == 'ambiguous').toList();
  bool maybeHas(Claim c, String k) => (c.maybe ?? []).any(
    (o) =>
        '${c.s.substring(prefix.length).replaceFirst('#', '|')}|${o.substring(prefix.length).replaceFirst('#', '|')}' ==
        k,
  );
  print(
    'Ambiguous: ${ambiguous.length}; gold target in maybe: ${ambiguous.where((c) => eligible.keys.any((k) => maybeHas(c, k))).length}',
  );
  print('Gold top-level variable edges: $vars');
  String percent(int a, int b) =>
      b == 0 ? 'n/a' : '${(100 * a / b).toStringAsFixed(1)}%';
  for (final allowed in [
    const {'extracted'},
    const {'extracted', 'inferred'},
  ]) {
    final selected = calls.where((c) => allowed.contains(c.sure)).toList();
    final ours = {for (final c in selected) key(c): c};
    final matching = ours.keys.where(eligible.containsKey).length;
    print(
      '\n${allowed.join('+')}: ${ours.length} edges, $matching matching, precision ${percent(matching, ours.length)}, recall ${percent(matching, eligible.length)}',
    );
    final hows = eligible.values.map((e) => e['how'] as String).toSet().toList()
      ..sort();
    for (final how in hows) {
      final group = eligible.entries
          .where((e) => e.value['how'] == how)
          .toList();
      print(
        '  $how: ${group.length}, recall ${percent(group.where((e) => ours.containsKey(e.key)).length, group.length)}',
      );
    }
    final misses = <String, List<String>>{};
    for (final entry in edges.entries.where((e) => !ours.containsKey(e.key))) {
      final e = entry.value;
      final file = e['file'] as String,
          from = e['from'] as String,
          toFile = e['toFile'] as String,
          to = e['to'] as String;
      final kind = from.startsWith('var:')
          ? 'call in top-level variable'
          : e['how'] == 'prefixed'
          ? 'prefixed import call'
          : e['how'] == 'unqualifiedStatic'
          ? 'unqualified static in own class'
          : !(defs[toFile]?.contains(to) ?? false)
          ? 'target name not in map defs'
          : !(defs[file]?.contains(from) ?? false)
          ? 'from not in map defs'
          : ours.keys.any((k) {
              final p = k.split('|');
              return p[0] == file &&
                  p[1] == from &&
                  p[3] == to &&
                  p[2] != toFile;
            })
          ? 'resolved to another file'
          : ambiguous.any((c) => maybeHas(c, entry.key))
          ? 'ambiguous (target in maybe)'
          : 'reached through a second re-export/other';
      misses.putIfAbsent(kind, () => []).add(entry.key);
    }
    void report(String title, Map<String, List<String>> groups) {
      print(title);
      final names = groups.keys.toList()
        ..sort((a, b) {
          final n = groups[b]!.length.compareTo(groups[a]!.length);
          return n != 0 ? n : a.compareTo(b);
        });
      for (final name in names.take(20)) {
        final examples = groups[name]!..sort();
        print('  $name: ${examples.length}; ${examples.take(2).join('; ')}');
      }
    }

    report('Misses:', misses);
    final falseEdges = <String, List<String>>{};
    for (final entry in ours.entries.where((e) => !edges.containsKey(e.key))) {
      final c = entry.value;
      final parts = entry.key.split('|');
      final kind =
          sites['${parts[0]}:${c.src.line}:${parts[3]}'] ??
          'no call site at that line (declaration, pattern, or line drift)';
      falseEdges.putIfAbsent('$kind (${c.sure})', () => []).add(entry.key);
    }
    report('False edges:', falseEdges);
  }

  // Type uses (GF.7b): `uses_type` claims against the analyzer's named types.
  final typeGold = <String, Map<String, dynamic>>{};
  for (final raw in (gold['types'] as List? ?? const [])) {
    final e = raw as Map<String, dynamic>;
    typeGold.putIfAbsent(
      '${e['file']}|${e['from']}|${e['toFile']}|${e['to']}',
      () => e,
    );
  }
  final uses = repoMapClaims(map, at: 'x')
      .where(
        (c) =>
            c.r == 'uses_type' &&
            c.src.id.startsWith(prefix) &&
            included(c.src.id.substring(prefix.length)),
      )
      .toList();
  final useCounts = <String, int>{};
  for (final c in uses) {
    useCounts[c.sure] = (useCounts[c.sure] ?? 0) + 1;
  }
  print(
    '\nType uses by sure: ${(useCounts.keys.toList()..sort()).map((s) => '$s=${useCounts[s]}').join(', ')}; gold ${typeGold.length}',
  );
  for (final allowed in [
    const {'extracted'},
    const {'extracted', 'inferred'},
  ]) {
    final ours = {
      for (final c in uses.where((c) => allowed.contains(c.sure))) key(c): c,
    };
    final matching = ours.keys.where(typeGold.containsKey).length;
    print(
      'types ${allowed.join('+')}: ${ours.length} edges, $matching matching, precision ${percent(matching, ours.length)}, recall ${percent(matching, typeGold.length)}',
    );
    final missed = typeGold.keys.where((k) => !ours.containsKey(k)).toList()
      ..sort();
    final wrong = ours.keys.where((k) => !typeGold.containsKey(k)).toList()
      ..sort();
    print('  missed e.g. ${missed.take(4).join('; ')}');
    print('  false e.g. ${wrong.take(4).join('; ')}');
  }
}
