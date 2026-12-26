// Real-data check of the Part of cell (W55.T121). Skipped unless PART_OF_VAULT
// names a vault copy with `_index/index.json`. Read only: nothing is written.
//
//   PART_OF_VAULT=<app folder>/backups/w55-mac-check/vault \
//     flutter test test/part_of/part_of_titles_vault_copy_test.dart
//
// For every kind that has notes with a parent it loads the kind's table and
// checks that no Part of cell shows a note id whose note has a title (since
// Wave 56 the cell holds links: a titled parent must be labelled).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/table/entity_table_source.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  final vault = Platform.environment['PART_OF_VAULT'];

  test('no Part of cell shows the id of a titled note', () async {
    final index = decodeVaultIndexBytes(
      File('$vault/_index/index.json').readAsBytesSync(),
    );
    final titled = {
      for (final note in index.notes)
        if (note.id.isNotEmpty && note.title.trim().isNotEmpty) note.id,
    };
    final kinds = {
      for (final note in index.notes)
        if (note.partOf.isNotEmpty) note.kind,
    };
    var rows = 0, shownAsTitle = 0, leftAsIs = 0;
    final rawIds = <String>[];
    for (final kind in kinds) {
      final source = EntityTableSource(
        kind: kind,
        notes: () => index.notes,
        mutateNote: (path, mutate) async => false,
        createEntity: (name, fields) async => null,
      );
      final data = await source.load();
      final column = data.columns.indexWhere((c) => c.name == 'part_of');
      expect(column, isNot(-1), reason: kind);
      final byPath = {for (final note in index.notes) note.path: note};
      for (var i = 0; i < data.rows.length; i++) {
        final note = byPath[data.rowPaths[i]]!;
        if (note.partOf.isEmpty) continue;
        rows++;
        // The cell holds link text: a titled parent must carry its title as
        // the label; a link with only an id would show the raw id.
        for (final link in entityLinks(data.rows[i][column])) {
          if (!titled.contains(link.target)) {
            leftAsIs++;
          } else if (link.label == null) {
            rawIds.add('$kind: ${note.path}');
          } else {
            shownAsTitle++;
          }
        }
      }
    }
    // ignore: avoid_print
    print(
      'kinds ${kinds.length}, rows with a parent $rows, ids shown as titles '
      '$shownAsTitle, values left as they are $leftAsIs, raw ids ${rawIds.length}',
    );
    expect(rawIds, isEmpty);
  }, skip: vault == null);
}
