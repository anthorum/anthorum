import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/anthorum_assets.dart';

// Found on the P30 2026-12-05: pubspec listed the package folder but not src/,
// so Print failed with "file not found (src/page.typ)" while every test passed.
void main() {
  test('every bundled Typst package file ships to _system/packages', () async {
    final managed = (await AnthorumAssets.load()).managedVaultFiles;
    final root = Directory('typst/packages');
    final onDisk = [
      for (final f in root.listSync(recursive: true))
        // Tests and the README's examples are no part of what a board needs.
        if (f is File &&
            f.path.endsWith('.typ') &&
            !f.path.contains('/tests/') &&
            !f.path.contains('/examples/'))
          '_system/packages/${f.path.substring('typst/packages/'.length)}',
    ];
    expect(onDisk, isNotEmpty);
    for (final path in onDisk) {
      expect(managed.containsKey(path), isTrue, reason: '$path is not bundled');
    }
  });
}
