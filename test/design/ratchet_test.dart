import 'package:flutter_test/flutter_test.dart';
import '../../tool/design_ratchet.dart';

Map<String, Object?> screens({
  Map<String, Object?>? frames,
  Map<String, Object?>? baseline,
}) => {
  'schema': 1,
  'frames': frames ?? <String, Object?>{},
  'baseline':
      baseline ??
      <String, Object?>{
        'covered': 0,
        'manual': 0,
        'drift': 0,
        'hashes': <String, String>{},
      },
};

List<String> check(
  Map<String, Object?> data, {
  Map<String, String> hashes = const {},
  String? Function(String) readTest = _noTest,
}) => checkRatchet(screens: data, specHashes: hashes, readTest: readTest);

String? _noTest(String _) => null;

void main() {
  group('specHash', () {
    test('is stable when map key order changes', () {
      expect(
        specHash(
          {
            'z': 1,
            'nested': {'b': 2, 'a': 3},
          },
          {'dark': true},
        ),
        specHash(
          {
            'nested': {'a': 3, 'b': 2},
            'z': 1,
          },
          {'dark': true},
        ),
      );
    });

    test('changes when a value changes', () {
      expect(specHash({'x': 1}, {}), isNot(specHash({'x': 2}, {})));
    });

    test('preserves light and dark order', () {
      expect(specHash({'x': 1}, {'x': 2}), isNot(specHash({'x': 2}, {'x': 1})));
    });
  });

  group('checkRatchet', () {
    test('reports missing and un-hashed entries except planned frames', () {
      final result = check(
        screens(
          frames: {
            'orphan': {'status': 'covered', 'test': 'orphan_test.dart'},
            'planned': {'status': 'pending', 'reason': 'W60.9'},
          },
        ),
        hashes: {'missing': 'h1'},
        readTest: (_) => 'missing',
      );
      expect(
        result,
        contains('frame missing has no entry in design/screens.json'),
      );
      expect(result.any((message) => message.contains('orphan')), isTrue);
      expect(result.any((message) => message.contains('planned')), isFalse);
    });

    test('validates statuses and manual reasons', () {
      final result = check(
        screens(
          frames: {
            'unknown': {'status': 'done'},
            'no-reason': {'status': 'manual', 'reason': '  '},
          },
        ),
      );
      expect(result.any((message) => message.contains('unknown')), isTrue);
      expect(result.any((message) => message.contains('no-reason')), isTrue);
    });

    test('covered frames need a readable test that names the frame', () {
      final data = screens(
        frames: {
          'absent': {'status': 'covered', 'test': 'absent_test.dart'},
          'unnamed': {'status': 'covered', 'test': 'unnamed_test.dart'},
          'no-path': {'status': 'covered'},
        },
      );
      final result = check(
        data,
        hashes: {'absent': 'a', 'unnamed': 'b', 'no-path': 'c'},
        readTest: (path) =>
            path == 'unnamed_test.dart' ? 'test for some other frame' : null,
      );
      expect(result.any((message) => message.contains('absent')), isTrue);
      expect(result.any((message) => message.contains('unnamed')), isTrue);
      expect(result.any((message) => message.contains('no-path')), isTrue);
    });

    test(
      'requires a screen or frame drift reason for every known drift text',
      () {
        final result = check(
          screens(
            frames: {
              'a': {
                'status': 'manual',
                'reason': 'not automated',
                'knownDrift': ['Team B', 'header'],
                'driftReasons': {'Team B': 'screen: legacy layout'},
              },
            },
          ),
        );
        expect(result.any((message) => message.contains('header')), isTrue);
      },
    );

    test(
      'ratchets covered, manual, and total drift counts but not pending',
      () {
        final result = check(
          screens(
            frames: {
              'a': {
                'status': 'manual',
                'reason': 'shell required',
                'knownDrift': ['one', 'two'],
                'driftReasons': {'one': 'frame: known', 'two': 'screen: known'},
              },
              'p': {'status': 'pending', 'reason': 'W60.9'},
            },
            baseline: {'covered': 2, 'manual': 0, 'drift': 1, 'hashes': {}},
          ),
        );
        expect(
          result.any(
            (message) => message.contains('covered') && message.contains('2'),
          ),
          isTrue,
        );
        expect(
          result.any(
            (message) => message.contains('manual') && message.contains('0'),
          ),
          isTrue,
        );
        expect(
          result.any(
            (message) => message.contains('drift') && message.contains('1'),
          ),
          isTrue,
        );
      },
    );

    test('reports changed covered frame hashes with the rerun instruction', () {
      final result = check(
        screens(
          frames: {
            'a': {'status': 'covered', 'test': 'a_test.dart'},
          },
          baseline: {
            'covered': 1,
            'manual': 0,
            'drift': 0,
            'hashes': {'a': 'old'},
          },
        ),
        hashes: {'a': 'new'},
        readTest: (_) => 'a is covered',
      );
      expect(
        result,
        contains(
          'frame a changed since its screen last matched: rerun its test, then dart run tool/screen_lists.dart',
        ),
      );
    });

    test('accepts an all-good fixture', () {
      final data = screens(
        frames: {
          'a': {
            'status': 'covered',
            'test': 'test/design/a_test.dart',
            'knownDrift': ['Team B'],
            'driftReasons': {'Team B': 'screen: spacing'},
          },
          'b': {'status': 'manual', 'reason': 'needs the app shell'},
          'c': {'status': 'pending', 'reason': 'W60.9'},
        },
        baseline: {
          'covered': 1,
          'manual': 1,
          'drift': 1,
          'hashes': {'a': 'ha'},
        },
      );
      expect(
        check(data, hashes: {'a': 'ha'}, readTest: (_) => 'a_test covers a'),
        isEmpty,
      );
    });
  });

  group('updatedBaseline', () {
    test('adopts better counts and current covered hashes', () {
      final result = updatedBaseline(
        screens: screens(
          frames: {
            'a': {'status': 'covered', 'test': 'a_test.dart'},
            'b': {'status': 'covered', 'test': 'b_test.dart'},
            'c': {'status': 'manual', 'reason': 'shell'},
          },
          baseline: {
            'covered': 1,
            'manual': 2,
            'drift': 2,
            'hashes': {'a': 'old'},
          },
        ),
        specHashes: {'a': 'new-a', 'b': 'new-b'},
      );
      expect(result['covered'], 2);
      expect(result['manual'], 1);
      expect(result['drift'], 0);
      expect(result['hashes'], {'a': 'new-a', 'b': 'new-b'});
    });

    test('a new covered frame admits its own drift without a hand edit', () {
      final result = updatedBaseline(
        screens: screens(
          frames: {
            'a': {'status': 'covered', 'test': 'a_test.dart'},
            'n': {
              'status': 'covered',
              'test': 'n_test.dart',
              'knownDrift': ['x', 'y', 'z'],
            },
          },
          baseline: {
            'covered': 1,
            'manual': 0,
            'drift': 0,
            'hashes': {'a': 'ha'},
          },
        ),
        specHashes: {'a': 'ha', 'n': 'hn'},
      );
      expect(result['drift'], 3);
      expect(result['hashes'], {'a': 'ha', 'n': 'hn'});
    });

    test('one more entry on a frame that already has a hash is refused', () {
      expect(
        () => updatedBaseline(
          screens: screens(
            frames: {
              'a': {
                'status': 'covered',
                'test': 'a_test.dart',
                'knownDrift': ['x'],
              },
            },
            baseline: {
              'covered': 1,
              'manual': 0,
              'drift': 0,
              'hashes': {'a': 'ha'},
            },
          ),
          specHashes: {'a': 'ha'},
        ),
        throwsStateError,
      );
    });

    test('throws when any count would get worse', () {
      expect(
        () => updatedBaseline(
          screens: screens(
            frames: {
              'a': {'status': 'manual', 'reason': 'shell'},
            },
            baseline: {'covered': 0, 'manual': 0, 'drift': 0, 'hashes': {}},
          ),
          specHashes: {},
        ),
        throwsStateError,
      );
    });
  });
}
