import 'dart:io';

import 'package:test/test.dart';

/// The app (`typst_flutter`), Anthorum's engine (`anthorum-engine`, for `anthorum lsp`
/// and `anthorum preview`) and the Typst CLI that CI tests against must be the
/// same Typst release, so a note never compiles in one and fails in another.
/// Raise them together. (Tinymist practice 13, LSP.19.)
void main() {
  String lockVersion(String lock) {
    final text = File(lock).readAsStringSync();
    final match = RegExp(
      r'^name = "typst"\nversion = "([^"]+)"',
      multiLine: true,
    ).firstMatch(text);
    expect(match, isNotNull, reason: 'no typst crate in $lock');
    return match![1]!;
  }

  test('app, engine and CI use one Typst version', () {
    final repo = Directory.current.parent.parent.path;
    final app = lockVersion('$repo/packages/typst_flutter/rust/Cargo.lock');
    final engine = lockVersion('$repo/packages/anthorum_engine/Cargo.lock');
    for (final file in ['workflows/ci.yml', 'actions/flutter/action.yml']) {
      final ci = RegExp(r'typst-version:\s*(\S+)')
          .firstMatch(File('$repo/.github/$file').readAsStringSync())
          ?.group(1);
      expect(ci, app, reason: '$file tests against another Typst CLI');
    }
    expect(engine, app, reason: 'anthorum-engine and typst_flutter differ');
  });
}
