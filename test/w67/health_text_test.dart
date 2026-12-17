import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/review_queue.dart';

void main() {
  const texts = {
    'missing-note-header': 'No Anthorum header, so the app cannot read this page',
    'auto-entities':
        'Contains an auto-generated entities block that should not be saved in the page',
    'unreadable': 'File cannot be read (bad encoding or permissions)',
    'typst-compile-error': 'Typst cannot compile this page',
    'metadata-fallback': 'Page details could not be read',
    'metadata-query-failed': 'Page details check failed',
    'invalid-note-id': 'Page id is not valid',
    'invalid-metadata-envelope': 'Page header fields are wrong or missing',
    'invalid-metadata-required-field': 'Page header fields are wrong or missing',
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
    'invalid-task-status': 'A task line has a bad id, status, date, priority or text',
    'invalid-task-id': 'A task line has a bad id, status, date, priority or text',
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
