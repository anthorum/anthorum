// Which files and tests reach a file, over the repo map's file imports: for the
// file view and the audit. The tests that a change needs are picked by
// tool/ci_scope.py.

import 'repo_map.dart';

// A string in a test that names a source file or folder: the test reads it
// from disk or starts it (`dart run bin/anthorum.dart`), with no import.
final _sourceString = RegExp(
  r'''['"](?:\$\{[^}'"\n]*\}/|\$\w+/)?((?:\.\./)*(?:packages/\w+/)?'''
  r'''(?:lib|bin|test|tool)(?:/[\w.-]+)*)/?['"]''',
);

// What stands before a folder that a test lists: `Directory(` or a `for` list.
final _lists = RegExp(r'(?:Directory\(|\bin \[[^\]\n]*)\s*$');

/// Which files import, export, `part` or name a file of [map], and which tests
/// list a folder. [testSources] is the text of the Dart files under the
/// `test/` folders, for what they read by path.
class TestWalk {
  TestWalk(RepoMap map, {required Map<String, String> testSources})
    : files = {for (final f in map.files) f.path: f} {
    for (final f in map.files) {
      for (final target in f.imports) {
        (users[target] ??= {}).add(f.path);
      }
    }
    testSources.forEach((path, text) {
      final package = RegExp(r'^packages/[^/]+/').stringMatch(path) ?? '';
      for (final m in _sourceString.allMatches(text)) {
        for (final base in [package, '']) {
          final named = _normalize('$base${m.group(1)}');
          if (files.containsKey(named)) {
            (users[named] ??= {}).add(path);
            break;
          }
          // A folder counts only where the test lists it: 'test' and 'lib' are
          // also ordinary words.
          if (_lists.hasMatch(text.substring(0, m.start)) &&
              files.keys.any((p) => p.startsWith('$named/'))) {
            (_folderReaders['$named/'] ??= {}).add(path);
            break;
          }
        }
      }
    });
  }
  final Map<String, RepoFile> files;
  final users = <String, Set<String>>{};
  final _folderReaders = <String, Set<String>>{};

  /// [paths] and every file that reaches one of them.
  Set<String> reaching(Iterable<String> paths) {
    final queue = [
      for (final path in paths) ...[
        path,
        for (final e in _folderReaders.entries)
          if (path.startsWith(e.key)) ...e.value,
      ],
    ];
    final seen = queue.toSet();
    for (var i = 0; i < queue.length; i++) {
      for (final user in users[queue[i]] ?? const <String>{}) {
        if (seen.add(user)) queue.add(user);
      }
    }
    return seen;
  }
}

String _normalize(String path) {
  final out = <String>[];
  for (final part in path.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..' && out.isNotEmpty) {
      out.removeLast();
    } else {
      out.add(part);
    }
  }
  return out.join('/');
}
