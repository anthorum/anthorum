// Real-vault check of the Typst table model (Wave 58, W58.14). Opt-in: set
// ANTHORUM_TABLES_VAULT to a vault COPY under <app folder>/backups/. The copy is only
// read (a digest of every file is compared at the end); edits are compiled in a
// temp folder. The vault holds private notes: this test prints counts and
// kinds of mismatch with a table number, never any note text or path.
//
//   cd packages/anthorum_core
//   ANTHORUM_TABLES_VAULT=<app folder>/backups/w55-mac-check/vault \
//     dart test test/table/typst_table_vault_copy_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/src/table/typst_table.dart';

const _skipDirs = {
  'articles',
  'projects',
  'screenshots',
  '_index',
  '_system',
  'assets',
};

/// The end of the `#table(` at [start] in [s] (balanced), or null when unclosed.
int? _tableEnd(String s, int start) {
  final n = s.length;
  int? balanced(int from) {
    final open = s[from];
    final close = open == '(' ? ')' : (open == '[' ? ']' : '}');
    var i = from + 1;
    while (i < n) {
      final c = s[i];
      if (c == r'\') {
        i += 2;
      } else if (open != '[' && c == '"') {
        i++;
        while (i < n && s[i] != '"') {
          i += s[i] == r'\' ? 2 : 1;
        }
        if (i >= n) return null;
        i++;
      } else if (open != '[' && s.startsWith('//', i)) {
        final e = s.indexOf('\n', i);
        if (e < 0) return null;
        i = e + 1;
      } else if (open != '[' && s.startsWith('/*', i)) {
        final e = s.indexOf('*/', i + 2);
        if (e < 0) return null;
        i = e + 2;
      } else if (c == close) {
        return i + 1;
      } else if (c == '[' || (open != '[' && (c == '(' || c == '{'))) {
        final e = balanced(i);
        if (e == null) return null;
        i = e;
      } else if (open == '[' && c == '#') {
        final m = RegExp(
          r'^#[a-zA-Z_][\w.-]*\(',
        ).firstMatch(s.substring(i, i + 80 > n ? n : i + 80));
        if (m == null) {
          i++;
        } else {
          final e = balanced(i + m.end - 1);
          if (e == null) return null;
          i = e;
        }
      } else {
        i++;
      }
    }
    return null;
  }

  return balanced(start + 6);
}

List<(int, int)> _tables(String note) {
  final found = <(int, int)>[];
  var from = 0;
  while (true) {
    final start = note.indexOf('#table(', from);
    if (start < 0) break;
    final end = _tableEnd(note, start);
    if (end == null) {
      from = start + 7;
      continue;
    }
    found.add((start, end));
    from = end;
  }
  return found;
}

String _digest(File f) {
  final bytes = f.readAsBytesSync();
  var h = 0xcbf29ce484222325;
  for (final b in bytes) {
    h = ((h ^ b) * 0x100000001b3) & 0x7fffffffffffffff;
  }
  return '${bytes.length}:$h';
}

Map<String, String> _fingerprint(Directory root) => {
  for (final f in root.listSync(recursive: true).whereType<File>())
    f.path: _digest(f),
};

void main() {
  final dir = Platform.environment['ANTHORUM_TABLES_VAULT'];
  test(
    'tables of a vault copy: load, placement, round trip, edits compile',
    () async {
      final vault = Directory(dir!);
      final before = _fingerprint(vault);
      final work = await Directory.systemTemp.createTemp('w58_vault_tables_');
      final lib = File('../../typst/tylog/lib.typ').existsSync()
          ? File('../../typst/tylog/lib.typ')
          : File('typst/tylog/lib.typ');
      await Directory('${work.path}/_system').create();
      await lib.copy('${work.path}/_system/tylog.typ');
      const header = '#import "/_system/tylog.typ" as tylog\n';

      Future<bool> compiles(String note) async {
        File('${work.path}/a.typ').writeAsStringSync(note);
        final r = await Process.run('typst', [
          'compile',
          '--root',
          work.path,
          '${work.path}/a.typ',
          '${work.path}/a.pdf',
        ]);
        return r.exitCode == 0;
      }

      Future<List<List<int>>?> query(String table) async {
        File('${work.path}/q.typ').writeAsStringSync(
          '$header#show table.cell: it => { [#metadata((it.x, it.y, it.colspan, it.rowspan)) <c>]; it }\n$table\n',
        );
        final r = await Process.run('typst', [
          'query',
          '--root',
          work.path,
          '${work.path}/q.typ',
          '<c>',
          '--field',
          'value',
        ]);
        if (r.exitCode != 0) return null;
        return [
          for (final v in jsonDecode(r.stdout.toString()) as List<dynamic>)
            [for (final p in v as List<dynamic>) (p as num).toInt()],
        ];
      }

      final mismatches = <String>[];
      final loadRefusals = <String, int>{};
      final dirs = <String, int>{};
      final compiled = <String, int>{};
      final refused = <String, int>{};
      final noReason = <String>[];
      var notes = 0, unclosed = 0, found = 0, loaded = 0;
      var queried = 0, queryFailed = 0, placementOk = 0;
      var roundTripCells = 0, roundTripTables = 0;
      var baselineBad = 0, tableIndex = 0;

      final files =
          vault
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.typ'))
              .where((f) {
                final rel = f.path.substring(vault.path.length + 1);
                return !_skipDirs.contains(rel.split('/').first);
              })
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));

      for (final file in files) {
        final note = file.readAsStringSync();
        if (!note.contains('#table(')) continue;
        notes++;
        final top = file.path.substring(vault.path.length + 1).split('/').first;
        final tables = _tables(note);
        final all = RegExp(r'#table\(').allMatches(note).length;
        // Tables nested in another table's cell are not found on purpose.
        if (tables.isEmpty && all > 0) unclosed += all;
        bool? baseline;
        for (final (start, end) in tables) {
          final index = ++tableIndex;
          found++;
          dirs[top] = (dirs[top] ?? 0) + 1;
          final source = note.substring(start, end);
          final loadedTable = loadTypstTable(source);
          final model = loadedTable.model;
          if (model == null) {
            final reason = loadedTable.reason ?? '(none)';
            if (loadedTable.reason == null) {
              mismatches.add('table $index: refused without a reason');
            }
            loadRefusals[reason] = (loadRefusals[reason] ?? 0) + 1;
            continue;
          }
          loaded++;

          // (2) placement equals typst query.
          final actual = await query(source);
          if (actual == null) {
            queryFailed++;
          } else {
            queried++;
            // A header that repeats on every page is queried once per page.
            final a = actual.map((e) => e.toString()).toSet().toList()..sort();
            final p =
                model.grid.cells
                    .map(
                      (c) => [c.column, c.row, c.colSpan, c.rowSpan].toString(),
                    )
                    .toList()
                  ..sort();
            if (a.length != p.length) {
              mismatches.add(
                'table $index: placement differs, ${a.length} cells in Typst, ${p.length} in the model',
              );
            } else {
              var bad = -1;
              for (var i = 0; i < a.length; i++) {
                if (a[i] != p[i]) {
                  bad = i;
                  break;
                }
              }
              if (bad < 0) {
                placementOk++;
              } else {
                mismatches.add(
                  'table $index: placement differs at sorted cell $bad',
                );
              }
            }
          }

          // (3) no-op round trip on every plain cell.
          var tableRoundTrip = true;
          for (final cell in model.grid.cells) {
            final body = cell.child?.body;
            if (body == null) continue;
            final text = typstCellText(source.substring(body.start, body.end));
            if (!text.plain) continue;
            roundTripCells++;
            final patch = patchTypstCellText(
              model,
              cell.row,
              cell.column,
              text.text,
            );
            if (patch.source != source) {
              tableRoundTrip = false;
              mismatches.add(
                'table $index: no-op round trip changed the source at (${cell.row},${cell.column})'
                '${patch.source == null ? ' (refused)' : ''}',
              );
            }
          }
          if (tableRoundTrip) roundTripTables++;

          // (4) edits compile and touch only the edited range.
          baseline ??= await compiles(note);
          if (!baseline) baselineBad++;

          Future<void> check(
            String kind,
            TypstPatch? patch, {
            TypstRange? within,
          }) async {
            if (patch == null) return;
            final after = patch.source;
            if (after == null) {
              refused['$kind: ${patch.reason}'] =
                  (refused['$kind: ${patch.reason}'] ?? 0) + 1;
              if (patch.reason!.isEmpty) noReason.add('table $index: $kind');
              return;
            }
            if (within != null &&
                !(after.startsWith(source.substring(0, within.start)) &&
                    after.endsWith(source.substring(within.end)))) {
              mismatches.add(
                'table $index: $kind changed bytes outside the cell',
              );
              return;
            }
            final edited =
                note.substring(0, start) + after + note.substring(end);
            if (!edited.startsWith(note.substring(0, start)) ||
                !edited.endsWith(note.substring(end))) {
              mismatches.add(
                'table $index: $kind changed bytes outside the table',
              );
              return;
            }
            if (loadTypstTable(after).model == null) {
              mismatches.add('table $index: $kind result does not load');
              return;
            }
            if (!baseline!) return;
            if (await compiles(edited)) {
              compiled[kind] = (compiled[kind] ?? 0) + 1;
            } else {
              mismatches.add('table $index: $kind edit does not compile');
            }
          }

          PlacedCell? pick(bool plain) {
            for (final cell in model.grid.cells) {
              final body = cell.child?.body;
              if (body == null) continue;
              if (typstCellText(source.substring(body.start, body.end)).plain ==
                  plain) {
                return cell;
              }
            }
            return null;
          }

          final plainCell = pick(true);
          if (plainCell != null) {
            final body = plainCell.child!.body!;
            final old = typstCellText(source.substring(body.start, body.end));
            await check(
              'plain edit',
              patchTypstCellText(
                model,
                plainCell.row,
                plainCell.column,
                '${old.text}x',
              ),
              within: body,
            );
          }
          final richCell = pick(false);
          if (richCell != null) {
            final body = richCell.child!.body!;
            await check(
              'rich edit',
              patchTypstCellText(
                model,
                richCell.row,
                richCell.column,
                '${source.substring(body.start, body.end).trim()} x',
              ),
              within: body,
            );
          }
          await check('add row', addTypstRow(model));
          final bodyRows = model.grid.cells
              .where((c) => c.group == TypstGroup.body)
              .map((c) => c.row);
          if (bodyRows.isNotEmpty) {
            await check(
              'delete last body row',
              deleteTypstRow(model, bodyRows.reduce((a, b) => a > b ? a : b)),
            );
          }
          await check('add column', addTypstColumn(model, 'zz'));
          await check(
            'delete last column',
            deleteTypstColumn(model, model.grid.columns - 1),
          );
        }
      }

      final after = _fingerprint(vault);
      await work.delete(recursive: true);

      String sorted(Map<String, int> m) =>
          (m.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
              .map((e) => '  ${e.value}  ${e.key}')
              .join('\n');
      // ignore: avoid_print
      print(
        'notes with tables: $notes; tables found: $found (by folder: ${dirs.entries.map((e) => '${e.key}=${e.value}').join(', ')}); '
        'unclosed/unfound #table( in notes with none found: $unclosed\n'
        'loaded: $loaded; refused: ${found - loaded}\n${sorted(loadRefusals)}\n'
        'typst query: $queried compared, $queryFailed failed; placement matches: $placementOk\n'
        'no-op round trip: $roundTripCells plain cells, $roundTripTables tables clean\n'
        'notes whose baseline does not compile (tables): $baselineBad\n'
        'edits compiled per kind:\n${sorted(compiled)}\n'
        'refusals per kind and reason:\n${sorted(refused)}\n'
        'mismatches: ${mismatches.length}',
      );
      final kinds = <String, int>{};
      for (final m in mismatches) {
        final k = m
            .replaceFirst(RegExp(r'^table \d+: '), '')
            .replaceAll(RegExp(r'\(\d+,\d+\)'), '(r,c)')
            .replaceAll(RegExp(r'sorted cell \d+'), 'a cell')
            .replaceAll(
              RegExp(r'\d+ cells in Typst, \d+ in the model'),
              'cell counts',
            );
        kinds[k] = (kinds[k] ?? 0) + 1;
      }
      // ignore: avoid_print
      print('mismatch kinds:\n${sorted(kinds)}');
      for (final m in mismatches.take(40)) {
        // ignore: avoid_print
        print(m);
      }
      expect(noReason, isEmpty);
      expect(after, before, reason: 'the vault copy changed');
      expect(mismatches, isEmpty);
    },
    skip: dir == null
        ? 'set ANTHORUM_TABLES_VAULT to a vault copy to run'
        : null,
    timeout: const Timeout(Duration(minutes: 45)),
  );
}
