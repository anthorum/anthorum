import 'package:anthorum/diagnostics/exits.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an end told by Android becomes a report', () {
    final end = androidEnd({
      'at': 5,
      'reason': 'crash_native',
      'foreground': true,
      'status': 11,
      'frames': [
        'SIGSEGV SEGV_MAPERR',
        'libanthorum.so +0x1 save',
        'libc.so +0x2',
      ],
    });
    expect(
      (end['type'], end['value'], end['at']),
      ('NativeCrash', 'SIGSEGV SEGV_MAPERR', 5),
    );
    expect(end['frames'], ['libanthorum.so +0x1 save', 'libc.so +0x2']);
    expect(end['extra'], {'foreground': true, 'status': 11});
  });

  test('an app that only made room in the back did not fail', () {
    Map end(String reason, {required bool front}) => {
      'reason': reason,
      'foreground': front,
    };
    final told = androidEnds([
      end('low_memory', front: false),
      end('low_memory', front: true),
      end('crash', front: false),
    ]);
    expect(
      [for (final end in told) end['type']],
      ['OutOfMemory', 'AndroidCrash'],
    );
  });

  test('a crash of the Mac app names its version and time', () {
    final end = macEnd({
      'at': '2026-12-30T12:00:00.000Z',
      'version': '1.2.3',
      'build': '4',
      'exception': 'EXC_BAD_ACCESS',
      'signal': 'SIGSEGV',
      'frames': ['App +0x1'],
      'images': {'App': 'ab'},
    });
    expect(end['version'], '1.2.3+4');
    expect(end['value'], 'EXC_BAD_ACCESS SIGSEGV');
    expect(end['at'], DateTime.utc(2026, 12, 30, 12).millisecondsSinceEpoch);
  });
}
