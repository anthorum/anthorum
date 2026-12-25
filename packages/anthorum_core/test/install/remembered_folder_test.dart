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
