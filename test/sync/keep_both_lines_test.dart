import 'package:anthorum/nextcloud_sync/conflict_choice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps this device, then the other copy\'s new lines', () {
    const head = '= 2026-12-18\n\n';
    final both = keepBothLines(
      '$head- 13:57 testor\n- 14:07 from mac\n-\n',
      '$head- 13:57 testor\n- 14:20 from pc\n',
    );
    expect(both, '$head- 13:57 testor\n- 14:07 from mac\n- 14:20 from pc\n');
  });

  test('nothing new on the other side keeps this copy as is', () {
    expect(keepBothLines('a\nb\n', 'a\n'), 'a\nb\n');
  });
}
