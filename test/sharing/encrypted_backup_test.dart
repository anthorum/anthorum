import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/temp_dir.dart';

// Also in the core package. Here it runs with the app's own lock file: with
// archive 4.0.9 there, pages were lost while the test of the package passed.
void main() {
  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('backup'));
  tearDown(() => deleteTempDir(temp));

  test('encrypted backup keeps files with long names', () async {
    final home = '${temp.path}/Anthorum';
    // Around the 100 bytes of a tar name, in one and in two bytes a letter.
    final names = {
      for (final letter in ['a', 'ж'])
        for (var n = 20; n <= 120; n += 10) 'Vault/notes/${letter * n}.typ',
      'Vault/${'Folder with a long name/' * 5}page.typ',
      'Vault/${'Папка с длинным именем/' * 5}page.typ',
    };
    for (final name in names) {
      File('$home/$name')
        ..createSync(recursive: true)
        ..writeAsStringSync('= $name\n');
    }
    final out = '${temp.path}/backup.age';
    expect(await writeEncryptedBackup(home, out, 'pw'), names.length);
    final restored = '${temp.path}/Restored';
    expect(await restoreEncryptedBackup(out, restored, 'pw'), names.length);
    for (final name in names) {
      expect(File('$restored/$name').readAsStringSync(), '= $name\n');
    }
  });
}
