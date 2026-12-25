import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show LocalVaultStorage, builtInExtensionSummaries, scanVaultStorage;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/review_queue.dart';
import 'package:anthorum/table/database_screen.dart';
import 'package:anthorum/widgets/settings/maintenance_page.dart';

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

  testWidgets('the health report shows words, not codes', (tester) async {
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('health-words'),
    ))!;
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/report.json').writeAsStringSync(
      '{"issues": [{"code": "broken-link", "path": "a.typ"}]}',
    );
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: HealthReportPage(
            storage: LocalVaultStorage(dir),
            path: 'report.json',
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(
      find.text('A link points to a page that does not exist'),
      findsOneWidget,
    );
    expect(find.text('broken-link'), findsNothing);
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
    'invalid-task-status':
        'A task line has a bad id, status, date, priority or text',
    'invalid-task-id':
        'A task line has a bad id, status, date, priority or text',
  };

  test('every health code has plain words', () {
    for (final e in texts.entries) {
      expect(healthCodeText(e.key), e.value, reason: e.key);
    }
  });

  test('an unknown code is returned as is', () {
    expect(healthCodeText('plus-bullet'), 'plus-bullet');
    expect(healthCodeText('something-new'), 'something-new');
  });

  test('a finding without a format uses the plain words as its label', () {
    expect(
      const HealthFinding('notes/a.typ', 'missing-note-header').label,
      texts['missing-note-header'],
    );
    expect(const HealthFinding('notes/a.typ', 'x-y').label, 'x-y');
  });
}
