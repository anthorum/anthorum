// How often search finds the right page, on questions and a vault of your own.
// Skipped without ANTHORUM_QUALITY_DIR, a folder outside the repository with
// questions.json and a copy of the app's database (tylog.db). It prints counts
// only, never a question or a page. docs/dev/search-index.md, Search quality.
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
// The measurement loads typst_flutter's existing FRB dependency.
// ignore: depend_on_referenced_packages
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:typst_flutter/src/rust/frb_generated.dart';
import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/retrieval/hybrid_search.dart';
import 'package:anthorum/retrieval/semantic_search_controller.dart';
import 'package:anthorum_core/anthorum_core.dart';

final _env = Platform.environment;

void main() {
  final dir = _env['ANTHORUM_QUALITY_DIR'];
  test(
    'how often search finds the right page',
    () async {
      final questions = [
        for (final q
            in jsonDecode(File('$dir/questions.json').readAsStringSync())
                as List)
          (
            text: q['q'] as String,
            kind: q['kind'] as String,
            pages: (q['pages'] as List).cast<String>().toSet(),
          ),
      ];
      final root = Directory(_env['ANTHORUM_QUALITY_VAULT']!);
      final storage = ReadOnlyVaultStorage(LocalVaultStorage(root));
      final vault = await scanVaultStorage(
        storage,
        previous: await loadVaultIndex(storage),
      );
      final words = await PkmsSearchIndex.buildStorage(
        storage,
        vault,
        previous: await PkmsSearchIndex.loadStorage(
          storage,
          AnthorumVaultPaths.searchIndex,
        ),
      );
      await RustLib.init(
        externalLibrary: ExternalLibrary.open(_env['ANTHORUM_BENCH_DYLIB']!),
      );
      final db = AnthorumDatabase(NativeDatabase(File('$dir/tylog.db')));
      final semantic = SemanticSearchController(
        db: db,
        modelRoot: Directory(_env['ANTHORUM_BENCH_MODEL_DIR']!),
        pages: () => null,
      );
      await semantic.init();
      expect(semantic.searchable, isTrue);

      final places = <String, List<(String, int)>>{};
      final times = <int>[];
      final sureness = <String, Map<String, int>>{};
      for (final q in questions) {
        bool isPage(String path) => vault.notesByPath.containsKey(path);
        final strict = words.search(q.text);
        final clock = Stopwatch()..start();
        final some = words.search(q.text, someWords: true);
        times.add(clock.elapsedMilliseconds);
        final meaning = await semantic.searchNotes(q.text);
        List<PkmsSearchResult> withMeaning(List<PkmsSearchResult> found) =>
            mergeHybridSearchResults(
              keywordResults: found,
              vectorHits: meaning,
              resolveMissing: (path) => !isPage(path)
                  ? null
                  : PkmsSearchResult(
                      id: path,
                      path: path,
                      title: vault.notesByPath[path]!.title,
                      kind: 'note',
                      tags: const [],
                      score: 0,
                    ),
              limit: found.length < 20 ? 20 : found.length,
              query: q.text,
            );
        final app = withMeaning(some);
        final variants = <String, List<PkmsSearchResult>>{
          'every word': strict,
          'every word, meaning': withMeaning(strict),
          'some words (agents)': some,
          'some words, meaning (app)': app,
        };
        final close = {for (final hit in meaning.take(10)) hit.id};
        for (final (name, hits) in [('agents', some), ('app', app)]) {
          final top = hits.where((hit) => isPage(hit.path)).take(5);
          bool everyWord(PkmsSearchResult hit) =>
              strict.contains(hit) ||
              strict.any((other) => other.path == hit.path);
          final mark = top.any((h) => everyWord(h) && close.contains(h.path))
              ? '2 every word and meaning'
              : top.any(everyWord)
              ? '1 every word'
              : '0 some words or meaning only';
          final row = q.pages.isEmpty
              ? 'no answer exists'
              : top.any((hit) => q.pages.contains(hit.path))
              ? 'right page in 5'
              : 'right page missed';
          final counts = sureness[name] ??= {};
          counts['$row: $mark'] = (counts['$row: $mark'] ?? 0) + 1;
        }
        if (q.kind != 'none') {
          variants.forEach((name, paths) {
            (places[name] ??= []).add((
              q.kind,
              {
                for (final hit in paths)
                  if (isPage(hit.path)) hit.path,
              }.toList().indexWhere(q.pages.contains),
            ));
          });
        }
      }
      final kinds = {
        for (final q in questions)
          if (q.kind != 'none') q.kind,
      };
      final out = StringBuffer(
        'questions with an answer: ${places.values.first.length}\n'
        '| search | first | in 5 | in 10 | MRR | in 5: ${kinds.join(', ')} |\n',
      );
      places.forEach((name, found) {
        int within(int n, [String? kind]) => found
            .where((p) => (kind ?? p.$1) == p.$1 && p.$2 >= 0 && p.$2 < n)
            .length;
        final mrr =
            found.fold(0.0, (s, p) => s + (p.$2 < 0 ? 0 : 1 / (p.$2 + 1))) /
            found.length;
        out.writeln(
          '| $name | ${within(1)} | ${within(5)} | ${within(10)} | '
          '${mrr.toStringAsFixed(2)} | '
          '${[for (final kind in kinds) within(5, kind)].join(', ')} |',
        );
      });
      out.writeln('\nThe surest of the first five:');
      sureness.forEach((name, counts) {
        out.writeln('$name:');
        for (final row in counts.keys.toList()..sort()) {
          out.writeln('  $row ${counts[row]}');
        }
      });
      times.sort();
      out.writeln(
        'word search: middle ${times[times.length ~/ 2]} ms, slowest ${times.last} ms',
      );
      // ignore: avoid_print
      print(out);
      semantic.dispose();
      await db.close();
    },
    skip: dir == null ? 'Set ANTHORUM_QUALITY_DIR' : false,
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
