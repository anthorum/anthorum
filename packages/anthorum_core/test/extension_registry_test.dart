import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('the repo registry parses and names every built-in once', () {
    final entries = parseExtensionRegistry(
      File('../../$extensionRegistryPath').readAsStringSync(),
    );
    expect(
      entries.where((e) => e.isBuiltin).map((e) => e.id).toSet(),
      optionalBuiltInExtensions.keys.toSet(),
    );
    for (final e in entries) {
      expect(e.summary, isNotEmpty, reason: e.id);
      expect(e.adds, isNotEmpty, reason: e.id);
    }
  });

  test('bad entries are skipped, a bad file throws', () {
    final entries = parseExtensionRegistry(
      jsonEncode({
        'schema': 1,
        'entries': [
          {'id': 'family', 'kind': 'builtin', 'name': 'Family tree'},
          {'id': 'family', 'kind': 'builtin', 'name': 'Twice'},
          {'id': 'future', 'kind': 'builtin', 'name': 'Newer app'},
          {'id': 'p', 'kind': 'pack', 'name': 'No repo'},
          {'id': 'p2', 'kind': 'pack', 'name': 'Bad repo', 'repo': 'x'},
          {'id': 'Bad Id', 'kind': 'pack', 'name': 'X', 'repo': 'a/b'},
          {
            'id': 'chem',
            'kind': 'pack',
            'name': 'Chemistry',
            'repo': 'owner/chem-pack',
            'category': 'Classes',
            'adds': ['/element', ''],
          },
          'not a map',
        ],
      }),
    );
    expect(entries.map((e) => e.id), ['family', 'chem']);
    expect(entries.first.summary, builtInExtensionSummaries['family']);
    expect(entries.last.repo, 'owner/chem-pack');
    expect(entries.last.adds, ['/element']);
    expect(() => parseExtensionRegistry('{'), throwsFormatException);
    expect(
      () => parseExtensionRegistry('{"schema": 2, "entries": []}'),
      throwsFormatException,
    );
  });

  test('every built-in is listed; search matches any field', () {
    final all = withAllBuiltins(const []);
    expect(all, hasLength(optionalBuiltInExtensions.length));
    expect(searchExtensionRegistry(all, 'loans').map((e) => e.id), ['olt']);
    expect(searchExtensionRegistry(all, ' '), all);
  });
}
