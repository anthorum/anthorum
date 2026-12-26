import 'dart:io';

import 'package:anthorum/database/anthorum_database.dart';
import 'package:anthorum/database/note_persistence.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../packages/anthorum_core/test/support/search_questions.dart';

/// As long as pages are also in SQLite: what its full-text search finds, the
/// word index finds too. Goes with that table (FZ.5.5).
void main() {
  test(
    'the word index finds the first ten pages of the SQLite search',
    () async {
      final root = await Directory.systemTemp.createTemp('search_agreement_');
      addTearDown(() => root.delete(recursive: true));
      final db = AnthorumDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      for (final MapEntry(key: path, value: source) in searchPages.entries) {
        final file = File('${root.path}/$path');
        await file.parent.create(recursive: true);
        await file.writeAsString(source);
        await persistNoteSource(database: db, path: path, source: source);
      }
      final index = await PkmsSearchIndex.buildStorage(
        LocalVaultStorage(root),
        VaultIndex(
          notesByPath: {
            for (final MapEntry(key: path, value: source)
                in searchPages.entries)
              path: scanNote(path, source),
          },
          backlinksByTarget: const {},
        ),
      );
      var compared = 0;
      for (final question in searchQuestions.keys) {
        final ids = await db.searchNodeIds(question, limit: 10);
        final found = {for (final hit in index.search(question)) hit.id};
        compared += ids.length;
        expect(found, containsAll(ids), reason: question);
      }
      expect(compared, greaterThan(40));
    },
  );
}
