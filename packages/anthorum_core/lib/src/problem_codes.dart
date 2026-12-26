/// One catalogue of problem codes (LSP.15b), shared by `anthorum doctor`,
/// `vault-health`, the app's Problems and health screens and `anthorum lsp`, so a
/// problem has the same name everywhere. Every `PkmsProblem` code in the
/// sources must be listed here (`problem_codes_test.dart` fails otherwise).
const problemTitles = <String, String>{
  // Links (index; `anthorum lsp` uses the same codes).
  'broken-link': 'A link points to a page that does not exist',
  'ambiguous-link': 'A link fits more than one page',
  'duplicate-note-id': 'Two pages have the same id',
  'duplicate-alias': 'Two pages have the same alias',
  'deleted-note-leftover': 'A deleted page is still used',
  'unsure-claim': 'A machine claim waits for review',
  // Page header and metadata.
  'metadata-fallback': 'Page details could not be read',
  'metadata-query-failed': 'Page details check failed',
  'metadata-query-skipped': 'Page read as plain text',
  'invalid-note-id': 'Page id is not valid',
  'invalid-metadata-envelope': 'Page header fields are wrong or missing',
  'invalid-metadata-required-field': 'Page header fields are wrong or missing',
  'unverified-note-metadata': 'Page details not verified',
  'extension-note-kind': 'Unknown extension page kind',
  'ontology': 'Ontology file problem',
  'ontology-file': 'Ontology file problem',
  // Files.
  'missing-attachment': 'A linked file or image is missing',
  'unsafe-attachment-path': 'An attachment path points outside the vault',
  'sync-conflict': 'Sync conflict: two versions of this page',
  'custom-typst-helper': 'Custom Typst helper problem',
  'custom-typst-theme': 'Custom Typst theme problem',
  // Tasks.
  'invalid-task-date':
      'A task line has a bad id, status, date, priority or text',
  'invalid-task-id': 'A task line has a bad id, status, date, priority or text',
  'invalid-task-text': 'A task has no text',
  'invalid-task-status':
      'A task line has a bad id, status, date, priority or text',
  'invalid-task-priority':
      'A task line has a bad id, status, date, priority or text',
  'invalid-recurrence': 'A repeating task has a rule the app cannot read',
  // Index, sync and engine.
  'donor-skipped': 'Index publish note',
  'donor-publish-failed': 'Index publish note',
  'index-publish-held': 'Index publish note',
  'app-sync-failed': 'Sync failed',
  'app-index-failed': 'Indexing failed',
  'typst-engine-unavailable':
      'Typst is not available, pages are read without it',
  'typst-engine-stopped': 'Typst stopped while reading pages',
  // Health report only (`vault-health`).
  'plaintext-secret': 'Looks like a password is written in this page',
  'missing-note-header': 'No Anthorum header, so the app cannot read this page',
  'auto-entities':
      'Contains an auto-generated entities block that should not be saved in the page',
  'articles-off':
      'Articles is off: links in your log are not fetched. Turn it on in Settings > AI.',
  'merge-residue':
      'Leftovers from an old merge: metadata lines shown as text, repeated titles',
  'unreadable': 'File cannot be read (bad encoding or permissions)',
  'typst-compile-error': 'Typst cannot compile this page',
};

/// Plain words for a problem code; an unknown code is returned as is.
String problemTitle(String code) =>
    problemTitles[code] ??
    (code.startsWith('invalid-task-')
        ? problemTitles['invalid-task-date']!
        : code);
