import 'dart:io';

import 'package:anthorum_core/storage.dart';
import 'package:test/test.dart';

/// Removes the temporary file [losses] times, just before its rename.
base class _LosesTemporary extends IOOverrides {
  _LosesTemporary(this.losses);

  int losses;

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return path.endsWith('.tmp') ? _Temporary(file, this) : file;
  }
}

class _Temporary implements File {
  _Temporary(this._file, this._overrides);

  final File _file;
  final _LosesTemporary _overrides;

  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) => _file.writeAsBytes(bytes, mode: mode, flush: flush);

  @override
  Future<File> rename(String newPath) async {
    if (_overrides.losses-- > 0) await _file.delete();
    return _file.rename(newPath);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('atomic-write-'));
  tearDown(() => root.deleteSync(recursive: true));

  Future<void> write(int losses) => IOOverrides.runWithIOOverrides(
    () => writeFileAtomic(File('${root.path}/a.typ'), [65]),
    _LosesTemporary(losses),
  );

  test('a write survives a lost temporary file', () async {
    await write(2);
    expect(File('${root.path}/a.typ').readAsStringSync(), 'A');
    expect(root.listSync(), hasLength(1));
  });

  test('a write that keeps losing it fails', () async {
    await expectLater(write(3), throwsA(isA<PathNotFoundException>()));
  });
}
