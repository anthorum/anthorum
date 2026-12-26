import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

/// Another volume: a rename fails, and a copy stops halfway while [full].
base class _OtherVolume extends IOOverrides {
  _OtherVolume(this.from, {required this.full});
  final String from;
  final bool full;

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return path == from ? _Source(file, full: full) : file;
  }
}

/// The folder [from] is on another volume, whose disk is [full].
base class _OtherVolumeFolder extends IOOverrides {
  _OtherVolumeFolder(this.from, {required this.full});
  final String from;
  final bool full;

  @override
  Directory createDirectory(String path) {
    final folder = super.createDirectory(path);
    return path == from ? _SourceFolder(folder) : folder;
  }

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return full && path.endsWith('.part/notes/a.typ') ? _NoSpace(file) : file;
  }
}

class _NoSpace implements File {
  _NoSpace(this._file);
  final File _file;
  @override
  int lengthSync() => throw FileSystemException('no space left', _file.path);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SourceFolder implements Directory {
  _SourceFolder(this._folder);
  final Directory _folder;
  @override
  String get path => _folder.path;
  @override
  bool existsSync() => _folder.existsSync();
  @override
  Directory renameSync(String to) =>
      throw FileSystemException('cross-device link', path);
  @override
  List<FileSystemEntity> listSync({
    bool recursive = false,
    bool followLinks = true,
  }) => _folder.listSync(recursive: recursive, followLinks: followLinks);
  @override
  void deleteSync({bool recursive = false}) =>
      _folder.deleteSync(recursive: recursive);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Source implements File {
  _Source(this._file, {required this.full});
  final File _file;
  final bool full;

  @override
  String get path => _file.path;
  @override
  File renameSync(String to) =>
      throw FileSystemException('cross-device link', path);
  @override
  File copySync(String to) {
    if (!full) return _file.copySync(to);
    File(to).writeAsStringSync('ha');
    throw FileSystemException('no space left', to);
  }

  @override
  int lengthSync() => _file.lengthSync();
  @override
  void deleteSync({bool recursive = false}) => _file.deleteSync();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  ProcessResult result(int code, [String out = '', String err = '']) =>
      ProcessResult(0, code, out, err);

  for (final os in ['windows', 'macos']) {
    test('$os: a folder that was not remembered is reported (21.9)', () {
      expect(
        () => writeHomePointer(
          '/chosen',
          os: os,
          run: (_, _) => result(1, '', 'access denied'),
        ),
        throwsA(
          isA<FileSystemException>().having(
            (error) => error.message,
            'message',
            contains('access denied'),
          ),
        ),
      );
      writeHomePointer('/chosen', os: os, run: (_, _) => result(0));
      // Nothing was remembered, so there is nothing to forget.
      writeHomePointer(null, os: os, run: (_, _) => result(1));
    });
  }

  test('a pointer that can not be forgotten is reported (21.9)', () {
    expect(
      () => writeHomePointer(
        null,
        os: 'macos',
        run: (_, arguments) =>
            arguments.first == 'read' ? result(0, '/old\n') : result(1),
      ),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('a folder in any alphabet is read back from the registry', () {
    const path = r'D:\Мои записи\Anthorum';
    ProcessResult reg(String shown) =>
        result(0, '\r\n    Home    REG_SZ    $shown\r\n');
    String? read(String shown, ProcessResult shell) => readHomePointer(
      os: 'windows',
      run: (tool, _) => tool == 'reg' ? reg(shown) : shell,
    );
    final whole = result(0, '${base64.encode(utf8.encode(path))}\r\n');
    for (final shown in [r'D:\??? ??????\Anthorum', r'D:\Œ®¨\Anthorum']) {
      expect(read(shown, whole), path);
    }
    // Without PowerShell, what `reg` says.
    expect(read(r'D:\Notes', result(1)), r'D:\Notes');
    // A plain folder that is there needs no second look.
    final here = Directory.systemTemp.path;
    expect(read(here, whole), here);
  });

  group('a move to another volume (21.10)', () {
    late Directory home;
    late AppPaths paths;
    setUp(() {
      home = Directory.systemTemp.createTempSync('other_volume_');
      paths = AppPaths.resolve(environment: {'HOME': home.path}, os: 'linux')!;
    });
    tearDown(() => home.deleteSync(recursive: true));

    test('cut short leaves the old file and no half one', () {
      final from = '${home.path}/state.json',
          to = '${home.path}/new/state.json';
      File(from).writeAsStringSync('whole');
      List<String> move({required bool full}) => IOOverrides.runWithIOOverrides(
        () => applyLegacyMoves([LegacyMove(from, to)], paths),
        _OtherVolume(from, full: full),
      );
      expect(move(full: true).single, startsWith('kept'));
      expect(File(from).readAsStringSync(), 'whole');
      expect(Directory('${home.path}/new').listSync(), isEmpty);

      expect(move(full: false).single, startsWith('moved'));
      expect(File(to).readAsStringSync(), 'whole');
      expect(File(from).existsSync(), isFalse);
      expect(Directory('${home.path}/new').listSync(), hasLength(1));
    });

    test('a vault that can not move whole stays, and is opened there', () {
      final old = Directory('${home.path}/old')..createSync();
      final other = AppPaths(
        anthorum: '${home.path}/Anthorum',
        machine: old.path,
        home: home.path,
        separator: '/',
      );
      final from = '${old.path}/vaults/one';
      File('$from/notes/a.typ')
        ..createSync(recursive: true)
        ..writeAsStringSync('whole');
      File('$from/.anthorum/settings.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{}');
      Directory('${old.path}/vaults/two').createSync();
      File('${old.path}/vaults.json').writeAsStringSync(
        jsonEncode({
          'vaults': [
            {'path': from},
            {'path': '${old.path}/vaults/two'},
          ],
        }),
      );
      // Its parent is there already, so each vault moves by itself.
      Directory('${other.support}/vaults').createSync(recursive: true);
      List<Object?> opened({required bool full}) {
        IOOverrides.runWithIOOverrides(
          () => adoptPreviousSupport(other),
          _OtherVolumeFolder(from, full: full),
        );
        final json = jsonDecode(
          File('${other.support}/vaults.json').readAsStringSync(),
        );
        return [
          for (final vault in (json as Map)['vaults'] as List) vault['path'],
        ];
      }

      final to = '${other.support}/vaults';
      expect(opened(full: true), [from, '$to/two']);
      expect(File('$from/notes/a.typ').readAsStringSync(), 'whole');
      expect([for (final e in Directory(to).listSync()) e.path], ['$to/two']);

      expect(opened(full: false), ['$to/one', '$to/two']);
      expect(File('$to/one/notes/a.typ').readAsStringSync(), 'whole');
      expect(File('$to/one/.anthorum/settings.json').existsSync(), isTrue);
      expect(Directory(from).existsSync(), isFalse);
    });

    test('a vault is not mixed with another of its name', () {
      final other = AppPaths(
        anthorum: '${home.path}/Anthorum',
        machine: '${home.path}/old',
        home: home.path,
        separator: '/',
      );
      final from = '${home.path}/old/vaults/one',
          to = '${other.support}/vaults/one';
      File('$from/a.typ')
        ..createSync(recursive: true)
        ..writeAsStringSync('old');
      File('$to/b.typ')
        ..createSync(recursive: true)
        ..writeAsStringSync('new');
      File('${home.path}/old/vaults.json').writeAsStringSync(
        jsonEncode({
          'vaults': [
            {'path': from},
          ],
        }),
      );
      adoptPreviousSupport(other);
      expect(File('$from/a.typ').existsSync(), isTrue);
      expect(Directory(to).listSync(), hasLength(1));
      final json =
          jsonDecode(File('${other.support}/vaults.json').readAsStringSync())
              as Map;
      expect((json['vaults'] as List).single, {'path': from});
    });

    test('the list of vaults is moved and rewritten whole', () {
      final documents = Directory('${home.path}/docs')..createSync();
      File('${documents.path}/vaults.json').writeAsStringSync(
        jsonEncode({
          'vaults': [
            {'path': '${paths.previousSupport}/vaults/one'},
          ],
        }),
      );
      adoptPreviousSupport(paths, documents: documents.path);
      final json =
          jsonDecode(File('${paths.support}/vaults.json').readAsStringSync())
              as Map;
      expect((json['vaults'] as List).single, {
        'path': '${paths.support}/vaults/one',
      });
      expect(Directory(paths.support).listSync().map((e) => e.path), [
        '${paths.support}/vaults.json',
      ]);
    });
  });

  test('the Windows Path is read and written unexpanded (21.12)', () {
    final script = userPathScript(r"C:\Users\O'Neil\Anthorum\bin");
    expect(script, contains('DoNotExpandEnvironmentNames'));
    expect(script, contains("'ExpandString'"));
    expect(script, contains(r"$bin = 'C:\Users\O''Neil\Anthorum\bin'"));
    expect(script, isNot(contains('GetEnvironmentVariable')));
  });
}
