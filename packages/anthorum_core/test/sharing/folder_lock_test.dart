import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:archive/archive_io.dart';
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

  test('a damaged backup says that files are missing', () async {
    final tar = File('${temp.path}/backup.tar');
    final encoder = TarFileEncoder()..create(tar.path);
    for (final name in ['a.typ', 'b.typ', 'c.typ']) {
      final file = File('${temp.path}/$name')..writeAsStringSync(name);
      await encoder.addFile(file, name);
    }
    await encoder.close();
    // The header of b.typ, after the header and the text of a.typ.
    final bytes = tar.readAsBytesSync()..fillRange(1024, 1024 + 512, 65);
    tar.writeAsBytesSync(bytes);
    final out = File('${temp.path}/backup.age');
    await ageEncryptFile(tar, out, passphrase: 'pw');
    final restored = '${temp.path}/Restored';
    await expectLater(
      restoreEncryptedBackup(out.path, restored, 'pw'),
      throwsA(isA<DamagedBackup>()),
    );
    expect(File('$restored/a.typ').readAsStringSync(), 'a.typ');
  });

  test('a backup leaves nothing readable in the temporary folder', () async {
    final scratch = Directory('${temp.path}/tmp')..createSync();
    File('${temp.path}/Anthorum/page.typ')
      ..createSync(recursive: true)
      ..writeAsStringSync('= Page\n');
    final out = '${temp.path}/backup.age';
    await IOOverrides.runZoned(() async {
      await writeEncryptedBackup('${temp.path}/Anthorum', out, 'pw');
      expect(scratch.listSync(), isEmpty);
      await restoreEncryptedBackup(out, '${temp.path}/Restored', 'pw');
      expect(scratch.listSync(), isEmpty);
    }, getSystemTempDirectory: () => scratch);
  });

  test('a backup does not follow a link out of the folder', () async {
    File('${temp.path}/outside/private.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('private');
    File('${temp.path}/Anthorum/page.typ')
      ..createSync(recursive: true)
      ..writeAsStringSync('= Page\n');
    Link('${temp.path}/Anthorum/link').createSync('${temp.path}/outside');
    final out = '${temp.path}/backup.age';
    expect(await writeEncryptedBackup('${temp.path}/Anthorum', out, 'pw'), 1);
  });

  test('a backup can not write outside its folder', () async {
    for (final name in ['../x.typ', 'a/../../x.typ', r'a\x.typ', 'C:x.typ']) {
      final tar = File('${temp.path}/backup.tar');
      final encoder = TarFileEncoder()..create(tar.path);
      final file = File('${temp.path}/file')..writeAsStringSync('x');
      await encoder.addFile(file, name);
      await encoder.close();
      final out = File('${temp.path}/backup.age');
      await ageEncryptFile(tar, out, passphrase: 'pw');
      final restored = Directory('${temp.path}/Restored');
      await expectLater(
        restoreEncryptedBackup(out.path, restored.path, 'pw'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Unsafe path'),
          ),
        ),
        reason: name,
      );
      expect(restored.listSync(), isEmpty, reason: name);
    }
  });

  test('a folder key that can not be read opens nothing', () async {
    final lock = FolderLock('${temp.path}/System');
    await lock.turnOn('horse battery', const {});
    expect(await lock.opens('not a key'), isFalse);
  });

  test('the files of an old damaged backup come back', () async {
    final files = {
      'Vault/first.typ': 'first',
      'Vault/${'ж' * 110}.typ': 'long in two bytes a letter',
      'Vault/after.typ': 'after ' * 300,
      'Vault/${'Папка с длинным именем/' * 5}page.typ': 'deep',
      'Vault/${'a' * 120}.typ': 'long in one byte a letter',
      'Vault/last.typ': 'last',
    };
    final tar = File('${temp.path}/backup.tar')
      ..writeAsBytesSync(_oldTar(files));
    final out = File('${temp.path}/backup.age');
    await ageEncryptFile(tar, out, passphrase: 'pw');
    final restored = '${temp.path}/Restored';
    await expectLater(
      restoreEncryptedBackup(out.path, restored, 'pw'),
      throwsA(
        isA<DamagedBackup>().having((e) => e.count, 'count', files.length),
      ),
    );
    for (final MapEntry(key: name, value: text) in files.entries) {
      expect(File('$restored/$name').readAsStringSync(), text, reason: name);
    }
  });

  test('a name cut inside a letter keeps its whole letters', () async {
    // 6 + 2 * 48 bytes: the hundred end after half a letter.
    final tar = File('${temp.path}/backup.tar')
      ..writeAsBytesSync(_oldTar({'Vault/a${'ж' * 60}.typ': 'text'}));
    final out = File('${temp.path}/backup.age');
    await ageEncryptFile(tar, out, passphrase: 'pw');
    final restored = '${temp.path}/Restored';
    expect(await restoreEncryptedBackup(out.path, restored, 'pw'), 1);
    expect(File('$restored/Vault/a${'ж' * 46}').readAsStringSync(), 'text');
  });

  test('open copies of a stopped app go, one in use stays', () async {
    Directory folder(String name, {bool old = true}) {
      final made = Directory('${temp.path}/$name')..createSync();
      final tar = File('${made.path}/backup.tar')..writeAsStringSync('notes');
      if (old) {
        final past = DateTime.now().subtract(const Duration(hours: 3));
        tar.setLastModifiedSync(past);
        Process.runSync('touch', ['-d', '3 hours ago', made.path]);
      }
      return made;
    }

    final stopped = folder('anthorum-backupA');
    final locked = folder('anthorum-restoreB', old: false);
    File('${locked.path}/in-use').createSync();
    final running = folder('anthorum-sync-C', old: false);
    final other = folder('someone-backup');
    await sweepOpenCopies(temporary: temp);
    expect(stopped.existsSync(), isFalse);
    expect(locked.existsSync(), isFalse, reason: 'nobody holds its lock');
    expect(running.existsSync(), isTrue);
    expect(other.existsSync(), isTrue);
  }, testOn: 'linux');

  test('two files with one name in an old backup are both kept', () async {
    final tar = File('${temp.path}/backup.tar');
    final encoder = TarFileEncoder()..create(tar.path);
    for (final text in ['one', 'two']) {
      final file = File('${temp.path}/$text')..writeAsStringSync(text);
      await encoder.addFile(file, 'notes/cut na');
    }
    await encoder.close();
    final out = File('${temp.path}/backup.age');
    await ageEncryptFile(tar, out, passphrase: 'pw');
    final restored = '${temp.path}/Restored';
    expect(await restoreEncryptedBackup(out.path, restored, 'pw'), 2);
    expect(File('$restored/notes/cut na').readAsStringSync(), 'one');
    expect(File('$restored/notes/cut na 2').readAsStringSync(), 'two');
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

/// A tar as Anthorum up to 0.50.1 wrote it: a long name goes before its file
/// with a size in letters, so with other alphabets the rest is out of step.
Uint8List _oldTar(Map<String, String> files) {
  final out = BytesBuilder();
  void entry(String name, List<int> content, int size) {
    final header = Uint8List(512);
    void put(int at, List<int> bytes, int width) =>
        header.setRange(at, at + min(bytes.length, width), bytes);
    String octal(int value, int width) =>
        value.toRadixString(8).padLeft(width - 1, '0');
    put(0, utf8.encode(name), 100);
    for (final at in [100, 108, 116]) {
      put(at, ascii.encode(octal(0, 8)), 8);
    }
    put(124, ascii.encode(octal(size, 12)), 12);
    put(136, ascii.encode(octal(0, 12)), 12);
    put(148, ascii.encode('        '), 8);
    put(156, ascii.encode('0'), 1);
    final sum = header.fold(0, (a, b) => a + b);
    put(148, [...ascii.encode(sum.toRadixString(8).padLeft(6, '0')), 0, 32], 8);
    out
      ..add(header)
      ..add(content)
      ..add(Uint8List((512 - size % 512) % 512));
  }

  for (final MapEntry(key: name, value: text) in files.entries) {
    if (name.length > 100) {
      entry('././@LongLink', utf8.encode(name), name.length);
    }
    final content = utf8.encode(text);
    entry(name, content, content.length);
  }
  out.add(Uint8List(1024));
  return out.toBytes();
}
