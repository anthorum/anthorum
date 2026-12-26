import 'dart:io';
import 'dart:math';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('lock'));
  tearDown(() => temp.delete(recursive: true));

  test('saved passwords travel in the folder, opened by the password', () async {
    final system = '${temp.path}/System';
    final lock = FolderLock(system);
    expect(lock.isOn, isFalse);
    final key = await lock.turnOn('horse battery', {'ai-key:local': 'sk-1'});
    expect(lock.isOn, isTrue);
    expect(await lock.readAll(key), {'ai-key:local': 'sk-1'});
    await lock.put(key, 'github-token', 'gh-2');
    await lock.put(key, 'ai-key:local', null);
    expect(await lock.readAll(key), {'github-token': 'gh-2'});
    // No secret in plain text on disk.
    for (final f in Directory(system).listSync().whereType<File>()) {
      final text = String.fromCharCodes(f.readAsBytesSync());
      expect(text, isNot(contains('gh-2')));
      expect(text, isNot(contains('AGE-SECRET-KEY')));
    }

    // A copy on another computer: the keychain is empty, the password opens it.
    final copy = FolderLock(system);
    expect(await copy.opens(null), isFalse);
    expect(() => copy.unlock('wrong'), throwsA(isA<AgeNoMatch>()));
    final again = await copy.unlock('horse battery');
    expect(again, key);
    expect(await copy.opens(again), isTrue);
    expect(await copy.opens((await AgeIdentity.generate()).encoded), isFalse);

    await copy.changePassword(again, 'new one');
    expect(() => copy.unlock('horse battery'), throwsA(isA<AgeNoMatch>()));
    expect(await copy.unlock('new one'), key);

    // Not kept elsewhere: the lock and the passwords stay.
    await expectLater(
      copy.turnOff(key, keep: (_) async => throw StateError('refused')),
      throwsStateError,
    );
    expect(copy.isOn, isTrue);
    expect(await copy.readAll(key), {'github-token': 'gh-2'});

    Map<String, String>? kept;
    await copy.turnOff(key, keep: (all) async => kept = all);
    expect(kept, {'github-token': 'gh-2'});
    expect(copy.isOn, isFalse);
    expect(Directory(system).listSync(), isEmpty);
  });

  test('passwords saved at the same time all land', () async {
    final system = '${temp.path}/System';
    final key = await FolderLock(system).turnOn('horse battery', const {});
    await Future.wait([
      for (var i = 0; i < 8; i++) FolderLock(system).put(key, 'k$i', 'v$i'),
    ]);
    expect(await FolderLock(system).readAll(key), {
      for (var i = 0; i < 8; i++) 'k$i': 'v$i',
    });
  });

  test('encrypted backup of the whole folder restores byte for byte', () async {
    final home = Directory('${temp.path}/Anthorum');
    final big = List<int>.generate(200 * 1024 + 7, (i) => i * 31 % 251);
    File('${home.path}/Vault/Journal/2026-12-16.typ')
      ..createSync(recursive: true)
      ..writeAsStringSync('= Hello\n');
    File('${home.path}/Vault/assets/photo.jpg')
      ..createSync(recursive: true)
      ..writeAsBytesSync(big);
    File('${home.path}/System/settings.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');
    File('${home.path}/System/cache/thumb.bin')
      ..createSync(recursive: true)
      ..writeAsStringSync('skip');
    final out = '${home.path}/backup.age'; // inside the folder: left out
    final n = await writeEncryptedBackup(
      home.path,
      out,
      'pw',
      random: Random(1),
    );
    expect(n, 3);
    final bytes = File(out).readAsBytesSync();
    expect(isAgeFile(bytes), isTrue);
    expect(ageNeedsPassphrase(bytes), isTrue);

    final restored = '${temp.path}/Restored';
    expect(
      () => restoreEncryptedBackup(out, restored, 'nope'),
      throwsA(isA<AgeNoMatch>()),
    );
    expect(Directory(restored).existsSync(), isFalse);
    expect(await restoreEncryptedBackup(out, restored, 'pw'), 3);
    expect(File('$restored/Vault/assets/photo.jpg').readAsBytesSync(), big);
    expect(
      File('$restored/Vault/Journal/2026-12-16.typ').readAsStringSync(),
      '= Hello\n',
    );
    expect(File('$restored/System/cache/thumb.bin').existsSync(), isFalse);
    expect(
      () => restoreEncryptedBackup(out, restored, 'pw'),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('file and memory age agree', () async {
    final plain = List<int>.generate(64 * 1024 * 2, (i) => i % 7);
    final input = File('${temp.path}/in')..writeAsBytesSync(plain);
    final enc = File('${temp.path}/in.age');
    await ageEncryptFile(input, enc, passphrase: 'x');
    expect(await ageDecrypt(enc.readAsBytesSync(), passphrase: 'x'), plain);
    final mem = await ageEncrypt(plain, passphrase: 'x');
    final enc2 = File('${temp.path}/m.age')..writeAsBytesSync(mem);
    final dec = File('${temp.path}/out');
    await ageDecryptFile(enc2, dec, passphrase: 'x');
    expect(dec.readAsBytesSync(), plain);
    final empty = File('${temp.path}/empty')..writeAsBytesSync([]);
    await ageEncryptFile(empty, File('${temp.path}/e.age'), passphrase: 'x');
    expect(
      await ageDecrypt(
        File('${temp.path}/e.age').readAsBytesSync(),
        passphrase: 'x',
      ),
      isEmpty,
    );
  });
}
