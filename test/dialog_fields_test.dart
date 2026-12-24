import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A dialog still draws its fields while it closes. Disposing their
/// controller right after `await showDialog` breaks the page below; three
/// dialogs did (found by the every-button test). Let the field keep its own
/// text (`initialValue`, `onChanged`), or don't dispose.
void main() {
  test('no dialog field is disposed while its dialog closes', () {
    final faults = <String>[];
    for (final file
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))) {
      final source = file.readAsStringSync();
      for (final made in RegExp(
        r'^( {4,})(?:final|var) (\w+) = TextEditingController\(',
        multiLine: true,
      ).allMatches(source)) {
        // The same indent: in the function's own body, not in a callback
        // that waits for the dialog to be gone.
        final body = source.substring(made.end);
        final end = body.indexOf(
          RegExp('^ {0,${made[1]!.length - 1}}}', multiLine: true),
        );
        if (RegExp(
          '^${made[1]}${made[2]}\\.dispose\\(\\);',
          multiLine: true,
        ).hasMatch(end < 0 ? body : body.substring(0, end))) {
          faults.add('${file.path}: ${made[2]}');
        }
      }
    }
    expect(faults, isEmpty);
  });
}
