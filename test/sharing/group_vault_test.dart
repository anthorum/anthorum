import 'dart:io';

import 'package:anthorum/group_spaces.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

void main() {
  late Directory dir;
  late VaultRegistry registry;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('group-vault');
    registry = VaultRegistry(File('${dir.path}/vaults.json'), [], '');
  });
  tearDown(() => deleteTempDir(dir));

  test('a long name with a dash at the cut still makes a space', () async {
    // The id is cut to its last 41 letters; one of these cuts lands on a dash.
    for (final name in [
      for (var i = 4; i < 14; i++) '${'a' * i} ${'b' * (39 - i)}',
    ]) {
      final entry = await createGroupVault(
        registry,
        name: name,
        you: 'Ines',
        supportDirectory: dir,
      );
      expect((await groupSpaces([entry]))[entry.id]?.name, name);
    }
  });

  test('a problem is told in words, without the raw error', () {
    expect(
      groupProblem('send', StateError('Nothing changed')),
      'Nothing changed',
    );
    expect(
      groupProblem('send', const FileSystemException('full', '/a/b')),
      'Could not send. A file could not be read or saved. Try again.',
    );
    expect(groupProblem('send', Exception('x')), 'Could not send.');
  });
}
