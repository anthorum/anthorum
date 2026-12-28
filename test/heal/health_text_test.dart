import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show
        LocalVaultStorage,
        builtInExtensionSummaries,
        problemTitles,
        scanVaultStorage;
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum_ui/table/database_screen.dart';

void main() {
  test('an empty table says what belongs in it and how to add one', () {
    expect(
      emptyTableHint('person', canNew: true, narrowed: false),
      'Pages of the kind “person” are listed here. Press New to add one.',
    );
    expect(
      emptyTableHint('person', canNew: true, narrowed: true),
      'Nothing matches here yet.',
    );
  });

  test('a finding about the details of a page names no parser', () async {
    final dir = await Directory.systemTemp.createTemp('details-words');
    addTearDown(() => dir.delete(recursive: true));
    File('${dir.path}/notes/old.typ')
      ..createSync(recursive: true)
      ..writeAsStringSync('= Old page\n');
    final index = await scanVaultStorage(LocalVaultStorage(dir));
    expect(
      index.problems.singleWhere((p) => p.code == 'metadata-fallback').message,
      'The title and details at the top of this page could not be read fully.',
    );
  });

  test('the AI helpers line says where the text goes', () {
    expect(builtInExtensionSummaries['ai'], contains('the AI you connect'));
  });

  const texts = {
    'missing-note-header':
        'No Anthorum header, so the app cannot read this page',
    'auto-entities':
        'Contains an auto-generated entities block that should not be saved in the page',
    'unreadable': 'File cannot be read (bad encoding or permissions)',
    'typst-compile-error': 'Typst cannot compile this page',
    'metadata-fallback': 'Page details could not be read',
    'metadata-query-failed': 'Page details check failed',
    'invalid-note-id': 'Page id is not valid',
    'invalid-metadata-envelope': 'Page header fields are wrong or missing',
    'invalid-metadata-required-field':
        'Page header fields are wrong or missing',
    'missing-attachment': 'A linked file or image is missing',
    'unsafe-attachment-path': 'An attachment path points outside the vault',
    'unverified-note-metadata': 'Page details not verified',
    'sync-conflict': 'Sync conflict: two versions of this page',
    'ontology': 'Ontology file problem',
    'ontology-file': 'Ontology file problem',
    'custom-typst-helper': 'Custom Typst helper problem',
    'custom-typst-theme': 'Custom Typst theme problem',
    'extension-note-kind': 'Unknown extension page kind',
    'donor-skipped': 'Index publish note',
    'donor-publish-failed': 'Index publish note',
    'index-publish-held': 'Index publish note',
  };

  test('every health code has plain words', () {
    for (final e in texts.entries) {
      expect(problemTitles[e.key], e.value, reason: e.key);
    }
  });
}
