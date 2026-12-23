import 'package:anthorum/nextcloud_sync/conflict_merge.dart';
import 'package:flutter_test/flutter_test.dart';

String _keepBoth(String local, String remote) =>
    mergeConflictBlocks(conflictBlocks(local, remote));

void main() {
  test('keeps this device, then the other copy\'s new lines', () {
    const head = '= 2026-12-18\n\n';
    final both = _keepBoth(
      '$head- 13:57 testor\n- 14:07 from mac\n-\n',
      '$head- 13:57 testor\n- 14:20 from pc\n',
    );
    // The empty "-" stays: no line is dropped on the person's behalf.
    expect(both, '$head- 13:57 testor\n- 14:07 from mac\n-\n- 14:20 from pc\n');
  });

  test('nothing new on the other side keeps this copy as is', () {
    expect(_keepBoth('a\nb\n', 'a\n'), 'a\nb\n');
  });
}
