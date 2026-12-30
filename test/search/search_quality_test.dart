// How often search finds the right page, on questions and a vault of your own.
// Skipped without ANTHORUM_QUALITY_DIR, a folder outside the repository with
// questions.json, a copy of the app's database (tylog.db) and, for the output,
// room for result.json. It prints counts only, never a question or a page.
// docs/dev/testing.md, Search quality.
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
      final links = NoteLinks(vault);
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
      final details = <Object>[];
      for (final (number, q) in questions.indexed) {
        final strict = words.search(q.text, limit: 1000);
        final all = {
          for (final hit in strict)
            if (vault.notesByPath.containsKey(hit.path)) hit.path,
        }.toList();
        final some = [
          for (final hit in words.searchAnyWord(q.text, limit: 50))
            if (vault.notesByPath.containsKey(hit.path)) hit,
        ];
        final meaning = [
          for (final hit in await semantic.searchNotes(q.text, limit: 50))
            if (vault.notesByPath.containsKey(hit.id))
              (path: hit.id, score: hit.score),
        ];
        final today = mergeHybridSearchResults(
          keywordResults: strict.take(50),
          vectorHits: [
            for (final hit in meaning.take(20))
              VectorHit(id: hit.path, score: hit.score),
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
        final variants = <String, List<String>>{
          'agents today (all words)': all,
          'app today (words+meaning)': [
            ...{for (final hit in today) hit.path},
          ],
          'some words': [
            ...{...all, for (final hit in some) hit.path},
          ],
          'meaning': [for (final hit in meaning) hit.path],
          for (final weight in [0.0, 0.25, 0.5, 1.0]) ...{
            'words+some, links $weight': _paths(
              joinSearch(
                words: all,
                someWords: some,
                links: weight == 0 ? null : links,
                linkWeight: weight,
              ),
            ),
            'words+some+meaning, links $weight': _paths(
              joinSearch(
                words: all,
                someWords: some,
                meaning: meaning,
                links: weight == 0 ? null : links,
                linkWeight: weight,
              ),
            ),
          },
        };
        if (q.kind != 'none') {
          variants.forEach((name, paths) {
            (places[name] ??= []).add((
              q.kind,
              paths.indexWhere(q.pages.contains),
            ));
          });
        }
        details.add({
          'n': number,
          'kind': q.kind,
          'allWords': all.length,
          'share': [for (final hit in some.take(5)) hit.share],
          'meaning': [for (final hit in meaning) hit.score],
          'rightMeaning': [
            for (final hit in meaning)
              if (q.pages.contains(hit.path)) hit.score,
          ],
          'rightShare': [
            for (final hit in some)
              if (q.pages.contains(hit.path)) hit.share,
          ],
          'places': {
            for (final MapEntry(:key, :value) in variants.entries)
              key: value.indexWhere(q.pages.contains),
          },
        });
      }
      File('$dir/result.json').writeAsStringSync(jsonEncode(details));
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
      // Numbers only, to choose from which likeness a page counts as found.
      for (final row in details.cast<Map<String, Object?>>()) {
        List<String> few(String key, int n) => [
          for (final v in (row[key]! as List).cast<double>().take(n))
            v.toStringAsFixed(3),
        ];
        final meaning = row['meaning']! as List;
        out.writeln(
          '#${row['n']} ${row['kind']} all=${row['allWords']} '
          'share=${few('share', 3)} meaning=${few('meaning', 3)} '
          'last=${meaning.isEmpty ? '-' : (meaning.last as double).toStringAsFixed(3)} '
          'right: ${few('rightMeaning', 1)} ${few('rightShare', 1)}',
        );
      }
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
