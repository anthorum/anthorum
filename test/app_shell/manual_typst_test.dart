import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the Typst example of the manual uses names the helper has', () {
    final helper = File('typst/vault/anthorum.typ').readAsStringSync();
    final defined = {
      for (final name in RegExp(
        r'^#let ([\w-]+)',
        multiLine: true,
      ).allMatches(helper))
        name[1],
    };
    final blocks = RegExp(
      r'```typst\n(.*?)```',
      dotAll: true,
    ).allMatches(File('USER_MANUAL.md').readAsStringSync());
    final used = {
      for (final block in blocks)
        for (final name in RegExp(
          r'#(?:show: )?anthorum\.([\w-]+?)(?=\.with|\()',
        ).allMatches(block[1]!))
          name[1],
    };
    expect(used, contains('note'));
    expect(used.difference(defined), isEmpty);
  });
}
