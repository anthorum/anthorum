import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/screen_lists.dart';
import '../support/app_code.dart';

Marks _marks({List<String> frames = const []}) =>
    (surface: null, frames: frames, noFrame: null);

/// The list of screens for [code], where `good` is the only frame.
Made _inventory(String code, {Json old = const {}}) => inventoryOf(
  AppCode([], [], [])..add('lib/a.dart', code),
  screenClasses({'lib/a.dart': code}),
  {'good'},
  old,
);

String _screen(String name, [String above = '']) => '''
$above
class $name extends StatelessWidget {
  Widget build(BuildContext context) => Scaffold(body: Text('a'));
}
''';

const _dialog = '''
Future<void> ask(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => AlertDialog(title: const Text('Sure?')),
);
''';

void main() {
  test('the lists are what the command writes', () {
    for (final MapEntry(key: path, value: made) in madeLists().entries) {
      expect(made.problems, isEmpty, reason: made.problems.join('\n'));
      final now = jsonDecode(File(path).readAsStringSync()) as Map;
      final want = jsonDecode(listText(made.list)) as Map;
      for (final list in [now, want]) {
        // Two merged pull requests may each have counted their own frame.
        if (list['baseline'] case final Map counts) {
          counts.removeWhere((key, _) => key != 'hashes');
        }
      }
      expect(now, want, reason: '$path is old: run $command and commit it');
    }
  }, testOn: '!windows');

  group('screens and dialogs', () {
    test('a new screen without a frame fails', () {
      expect(_inventory(_screen('NewPage')).problems, [
        startsWith('NewPage (lib/a.dart) is a new screen'),
      ]);
    });

    test('a new dialog in a function fails', () {
      expect(_inventory(_dialog).problems, [
        startsWith('ask: Sure? (lib/a.dart:1) is a new screen'),
      ]);
    });

    test('a comment above it is all a new one needs', () {
      final made = _inventory(
        '${_screen('NewPage', '// Frame: good')}'
        '// No frame: progress only\n$_dialog',
      );
      expect(made.problems, isEmpty);
      expect(made.list['framed'], {
        'NewPage': ['good'],
      });
      expect((made.list['dialogs'] as Map)['parts'], {
        'ask: Sure?': 'progress only',
      });
    });

    test('a frame that is not drawn fails', () {
      expect(_inventory(_screen('NewPage', '// Frame: gone')).problems, [
        contains('names the frame gone'),
      ]);
    });

    test('an old one without a frame may stay and be renamed, not doubled', () {
      const old = {
        'unframed': {'OldPage': 'lib/a.dart'},
      };
      expect(_inventory(_screen('OldPage'), old: old).problems, isEmpty);
      expect(_inventory(_screen('Renamed'), old: old).problems, isEmpty);
      expect(
        _inventory(_screen('OldPage') + _screen('Second'), old: old).problems,
        [startsWith('Second (lib/a.dart)')],
      );
    });

    test('a dialog of a listed class is that class', () {
      final made = _inventory('''
${_screen('GoodSheet', '// Frame: good')}
Future<void> good(BuildContext context) =>
    showAppSheet<void>(context, builder: (_) => const GoodSheet());
''');
      expect(made.problems, isEmpty);
      expect((made.list['dialogs'] as Map)['framed'], isEmpty);
    });

    test('a comment holds for its own dialog only', () {
      final made = _inventory('''
Future<void> two(BuildContext context) async {
  // Frame: good
  await showDialog<void>(
    context: context,
    builder: (_) => AlertDialog(title: const Text('One')),
  );
  await showDialog<void>(
    context: context,
    builder: (_) => AlertDialog(title: const Text('Two')),
  );
}
''');
      expect(made.problems, [startsWith('two: Two (lib/a.dart:7)')]);
    });
  });

  group('frames', () {
    const old = {
      'frames': {
        'a': {'status': 'covered', 'test': 'test/a_test.dart'},
      },
      'baseline': {
        'covered': 1,
        'manual': 0,
        'drift': 0,
        'hashes': {'a': '1'},
      },
    };

    test('a new frame is added with the test that names it', () {
      final made = screensOf(
        old,
        {'a': '1', 'b': '2'},
        {'test/a_test.dart': "'a'", 'test/b_frames_test.dart': "'b dark'"},
      );
      expect(made.problems, isEmpty);
      expect((made.list['frames'] as Map)['b'], {
        'status': 'covered',
        'test': 'test/b_frames_test.dart',
      });
      expect((made.list['baseline'] as Map)['covered'], 2);
    });

    test('a new frame that no test names fails', () {
      final made = screensOf(old, {'a': '1', 'b': '2'}, {
        'test/a_test.dart': "'a'",
      });
      expect(made.problems, [startsWith('No test names the frame b')]);
    });

    test('a frame goes with its specs', () {
      final made = screensOf(old, {}, {});
      expect(made.problems, isEmpty);
      expect(made.list['frames'], isEmpty);
    });
  });

  group('features', () {
    Made features(Map<String, String> tops, [Map<String, String>? surfaces]) =>
        featuresOf(
          {
            'features': {
              'one': {
                'files': ['lib/one/'],
              },
              'two': {
                'surfaces': ['moreHelp'],
                'files': <String>[],
              },
            },
          },
          tops,
          surfaces ?? const {},
        );
    List<Object?> filesOf(Made made, String id) =>
        ((made.list['features'] as Map)[id] as Map)['files'] as List;

    test('a new file says its feature, or its surface does', () {
      final made = features(
        {
          'tool/a.py': '#!/usr/bin/env python3\n# Feature: two\n',
          'lib/b.dart': '',
          'lib/c.dart': '',
        },
        {'lib/b.dart': 'moreHelp'},
      );
      expect(filesOf(made, 'two'), ['tool/a.py', 'lib/b.dart']);
    });

    test('an unknown feature fails', () {
      expect(features({'lib/b.dart': '// Feature: three'}).problems, [
        contains('"Feature: three"'),
      ]);
    });
  });

  test('a comment above a class is read past its doc comment', () {
    final code = AppCode([], [], [])
      ..add('lib/a.dart', '// Frame: x, y\n/// Doc.\n@immutable\nclass A {}');
    expect(code.classes['A']!.marks.frames, _marks(frames: ['x', 'y']).frames);
  });
}
