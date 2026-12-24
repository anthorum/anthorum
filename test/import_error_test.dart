import 'dart:io';

import 'package:anthorum/import_error.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a failed import says what to do, never the raw error', () {
    expect(
      importErrorText(
        const FileSystemException(
          'writeFrom failed',
          '/vault/notes/a.typ',
          OSError('No space left on device', 28),
        ),
      ),
      startsWith('The disk is full.'),
    );
    expect(
      importErrorText(
        PlatformException(code: 'saf_error', message: 'write failed: ENOSPC'),
      ),
      startsWith('The disk is full.'),
    );
    for (final error in [
      const FileSystemException('Cannot open file', '/vault/notes/a.typ'),
      PlatformException(code: 'saf_timeout', message: 'write'),
      StateError('No element'),
    ]) {
      final text = importErrorText(error);
      expect(text, contains('Import it again'));
      expect(text, isNot(contains('Exception')));
      expect(text, isNot(contains('/vault')));
      expect(text, isNot(contains('No element')));
    }
  });
}
