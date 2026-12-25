import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  Map<String, Object?> vault([Map<String, Object?> change = const {}]) => {
    'id': 'demo',
    'kind': 'vault',
    'name': 'Demo',
    'repo': 'o/r',
    'tag': 'v1.0.0',
    'version': '1.0.0',
    'sha256': 'a' * 64,
    ...change,
  };
  List<RegistryEntry> read(Map<String, Object?> entry) =>
      parseExtensionRegistry(
        jsonEncode({
          'schema': 1,
          'entries': [entry],
        }),
      );

  test('a vault entry needs repo, tag, version and sha256', () {
    final entry = read(vault()).single;
    expect(entry.isVault, isTrue);
    expect(entry.tag, 'v1.0.0');
    expect(entry.version, '1.0.0');
    expect(entry.sha256, 'a' * 64);
    for (final bad in <Map<String, Object?>>[
      {'repo': null},
      {'repo': 'nope'},
      {'tag': null},
      {'tag': 'a/b'},
      {'version': null},
      {'version': 1},
      {'sha256': null},
      {'sha256': 'A' * 64},
      {'sha256': 'a' * 63},
    ]) {
      expect(read(vault(bad)), isEmpty, reason: '$bad');
    }
  });

  test('a pack may pin a release, but not with garbled values', () {
    final plain = {
      'kind': 'pack',
      'tag': null,
      'version': null,
      'sha256': null,
    };
    expect(read(vault(plain)).single.tag, isNull);
    expect(read(vault({'kind': 'pack'})).single.sha256, 'a' * 64);
    expect(read(vault({'kind': 'pack', 'sha256': 'x'})), isEmpty);
  });

  test('the market adds free ids and never a built-in', () {
    const shipped = [
      RegistryEntry(id: 'family', kind: 'builtin', name: 'F', summary: ''),
    ];
    const market = [
      RegistryEntry(id: 'family', kind: 'vault', name: 'Fake', summary: ''),
      RegistryEntry(id: 'news', kind: 'builtin', name: 'N', summary: ''),
      RegistryEntry(id: 'demo', kind: 'vault', name: 'D', summary: ''),
      RegistryEntry(id: 'demo', kind: 'pack', name: 'D2', summary: ''),
    ];
    expect(mergeRegistries(shipped, market).map((e) => e.name), ['F', 'D']);
  });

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

  test('a broken entry does not take the id of a good one', () {
    final entries = parseExtensionRegistry(
      jsonEncode({
        'schema': 1,
        'entries': [
          vault({'repo': 'nope'}),
          vault({'name': 'Good'}),
        ],
      }),
    );
    expect(entries.single.name, 'Good');
  });
}
