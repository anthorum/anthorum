import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

/// LSP.15b: every problem code the app, the CLI and the editor emit has a
/// name in [problemTitles], so it reads the same everywhere.
void main() {
  test('every emitted problem code is in the catalogue', () {
    final emitted = <String>{
      // Built from a variable, so listed by hand.
      'broken-link', 'ambiguous-link', 'duplicate-note-id', 'duplicate-alias',
    };
    final patterns = [
      RegExp(r"PkmsProblem\(\s*code:\s*'([a-z0-9-]+)'"),
      RegExp(r"'code': '([a-z0-9-]+)'"),
      RegExp(r"'code': ambiguous \? '([a-z0-9-]+)' : '([a-z0-9-]+)'"),
    ];
    for (final dir in ['lib', 'bin', '../../lib']) {
      for (final file in Directory(dir).listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        final source = file.readAsStringSync();
        for (final pattern in patterns) {
          for (final match in pattern.allMatches(source)) {
            for (var g = 1; g <= match.groupCount; g++) {
              emitted.add(match.group(g)!);
            }
          }
        }
      }
    }
    expect(emitted.length, greaterThan(25));
    expect(emitted.difference(problemTitles.keys.toSet()), isEmpty);
  });

  test('titles are plain words; unknown codes pass through', () {
    expect(problemTitle('broken-link'), contains('does not exist'));
    expect(problemTitle('invalid-task-something'), contains('task line'));
    expect(problemTitle('brand-new-code'), 'brand-new-code');
  });
}
