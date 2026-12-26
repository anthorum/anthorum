import 'dart:async';
import 'dart:io';

import 'package:anthorum_ui/error_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String said(Object error) => errorText(error, doing: 'save the note');

  test('known causes are said in words, without the raw error', () {
    const secret = '/home/ana/diary.typ';
    final causes = <Object, String>{
      const FileSystemException('write', secret, OSError('No space left', 28)):
          'The disk is full.',
      const PathNotFoundException(secret, OSError('gone', 2)):
          'no longer there',
      const PathAccessException(secret, OSError('denied', 13)): 'not allowed',
      const FileSystemException('write', secret, OSError('odd', 77)):
          'could not be read or saved',
      const SocketException('Failed host lookup: $secret'): 'no connection',
      const HandshakeException(secret): 'certificate',
      TimeoutException(secret): 'took too long',
      const HttpException(secret): 'did not answer as expected',
    };
    for (final MapEntry(key: error, value: words) in causes.entries) {
      expect(said(error), startsWith('Could not save the note. '));
      expect(said(error), contains(words));
      expect(said(error), isNot(contains(secret)));
      expect(said(error), isNot(contains('Exception')));
    }
  });

  test('an error that says nothing useful adds nothing', () {
    expect(said(StateError('_debugLocked')), 'Could not save the note.');
  });
}
