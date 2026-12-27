import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:anthorum/widgets/settings/folder_lock_page.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/difficult_names.dart';
import '../support/temp_dir.dart';

final class _Picked extends PlatformFile {
  _Picked(this.path);
  @override
  final String path;
  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Picker extends FilePickerPlatform {
  _Picker({required this.file, required this.folder});
  final String file, folder;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => [_Picked(file)];

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => folder;
}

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

  /// Restores [backup] in Settings with the wrong and then the right password.
  Future<void> restore(WidgetTester tester, String backup) async {
    final before = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _Picker(file: backup, folder: temp.path);
    addTearDown(() => FilePickerPlatform.instance = before);
    await tester.pumpWidget(const MaterialApp(home: FolderLockPage()));
    Future<void> until(Finder finder) async {
      for (var i = 0; i < 400 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(finder, findsOneWidget);
    }

    await tester.tap(find.text('Restore encrypted backup'));
    for (final password in ['wrong', 'pw']) {
      await until(
        password == 'pw' ? find.text('Wrong password') : find.byType(TextField),
      );
      await tester.enterText(find.byType(TextField), password);
      await tester.tap(find.text('Restore'));
      // The dialog closes; the page then works in the background.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }
    await until(
      find.textContaining(
        RegExp(r'^Restored \d+ files|files are missing|Could not'),
      ),
    );
  }

  testWidgets('a backup is restored from Settings', (tester) async {
    final out = '${temp.path}/backup.age';
    await tester.runAsync(() async {
      for (final name in difficultNames) {
        File('${temp.path}/Anthorum/Vault/$name.typ')
          ..createSync(recursive: true)
          ..writeAsStringSync('= $name\n');
      }
      await writeEncryptedBackup('${temp.path}/Anthorum', out, 'pw');
    });
    await restore(tester, out);
    expect(
      find.textContaining('Restored ${difficultNames.length} files to'),
      findsOneWidget,
    );
    for (final name in difficultNames) {
      expect(
        File(
          '${temp.path}/Anthorum restored/Vault/$name.typ',
        ).readAsStringSync(),
        '= $name\n',
      );
    }
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('Settings says that a damaged backup misses files', (
    tester,
  ) async {
    final out = File('${temp.path}/backup.age');
    await tester.runAsync(() async {
      final tar = File('${temp.path}/backup.tar');
      final encoder = TarFileEncoder()..create(tar.path);
      for (final name in ['a.typ', 'b.typ']) {
        final file = File('${temp.path}/$name')..writeAsStringSync(name);
        await encoder.addFile(file, name);
      }
      await encoder.close();
      // The header of b.typ, after the header and the text of a.typ.
      final bytes = tar.readAsBytesSync()..fillRange(1024, 1024 + 512, 65);
      tar.writeAsBytesSync(bytes);
      await ageEncryptFile(tar, out, passphrase: 'pw');
    });
    await restore(tester, out.path);
    expect(find.textContaining('some files are missing'), findsOneWidget);
    expect(find.text('Use it'), findsNothing);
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
