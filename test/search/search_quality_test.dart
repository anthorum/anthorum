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
import 'package:anthorum/retrieval/cosine_search.dart';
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
            // The same question in other words or languages, as an agent asks.
            others: ((q['others'] as List?) ?? const []).cast<String>(),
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
      final sureness = <String, Map<String, int>>{};
      for (final q in questions) {
        Future<FoundPages> ask(String text) async => (
          words: {
            for (final hit in words.search(text, limit: 1000))
              if (vault.notesByPath.containsKey(hit.path)) hit.path,
          }.toList(),
          someWords: [
            for (final hit in words.searchAnyWord(text))
              if (vault.notesByPath.containsKey(hit.path)) hit,
          ],
          meaning: [
            for (final hit in await semantic.searchNotes(text, limit: 50))
              if (vault.notesByPath.containsKey(hit.id)) hit.id,
          ],
        );
        FoundPages noMeaning(FoundPages found) =>
            (words: found.words, someWords: found.someWords, meaning: const []);
        final own = await ask(q.text);
        final others = [for (final text in q.others) await ask(text)];
        final strict = words.search(q.text, limit: 1000);
        final today = mergeHybridSearchResults(
          keywordResults: strict.take(50),
          vectorHits: [
            for (final path in own.meaning.take(20))
              VectorHit(id: path, score: 0),
          ],
          resolveMissing: (path) => PkmsSearchResult(
            id: path,
            path: path,
            title: vault.notesByPath[path]!.title,
            kind: 'note',
            tags: const [],
            score: 0,
          ),
          limit: 50,
          query: q.text,
        );
        final joined = joinSearch([own]);
        final asked = joinSearch([own, ...others]);
        final askedWords = joinSearch([own, ...others].map(noMeaning));
        final variants = <String, List<String>>{
          'agents before (every word)': own.words,
          'app before (every word, meaning)': [
            ...{for (final hit in today) hit.path},
          ],
          'some words': _paths(joinSearch([noMeaning(own)])),
          'some words, meaning': _paths(joined),
          'some words, asked in other words too': _paths(askedWords),
          'some words, meaning, asked in other words too': _paths(asked),
        };
        for (final (name, hits) in [
          ('some words, meaning', joined),
          ('the same, asked in other words too', asked),
          ('no meaning, asked in other words too', askedWords),
        ]) {
          final top = hits.take(5).toList();
          final best = top.isEmpty
              ? 'nothing'
              : SearchSure
                    .values[top
                        .map((hit) => hit.sure.index)
                        .reduce((a, b) => a < b ? a : b)]
                    .name;
          final row = q.pages.isEmpty
              ? 'no answer exists'
              : top.any((hit) => q.pages.contains(hit.path))
              ? 'right page in 5'
              : 'right page missed';
          final counts = sureness[name] ??= {};
          counts['$row: $best'] = (counts['$row: $best'] ?? 0) + 1;
        }
        if (q.kind != 'none') {
          variants.forEach((name, paths) {
            (places[name] ??= []).add((
              q.kind,
              paths.indexWhere(q.pages.contains),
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
      // ignore: avoid_print
      print(out);
      semantic.dispose();
      await db.close();
    },
    skip: dir == null ? 'Set ANTHORUM_QUALITY_DIR' : false,
    timeout: const Timeout(Duration(minutes: 15)),
  );
}

List<String> _paths(List<JoinedHit> hits) => [for (final hit in hits) hit.path];
