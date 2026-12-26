import 'dart:async';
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

/// A disk with room for [room] bytes in each temporary file.
base class _FullDisk extends IOOverrides {
  _FullDisk(this.room);

  final int room;

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return path.endsWith('.tmp') ? _NoRoom(file, room) : file;
  }
}

class _NoRoom implements File {
  _NoRoom(this._file, this._room);

  final File _file;
  final int _room;

  Never _full() => throw FileSystemException(
    'writeFrom failed',
    _file.path,
    const OSError('No space left on device', 28),
  );

  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) async {
    await _file.writeAsBytes(bytes.take(_room).toList());
    _full();
  }

  @override
  void writeAsBytesSync(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) {
    _file.writeAsBytesSync(bytes.take(_room).toList());
    _full();
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) => _file.delete();

  @override
  void deleteSync({bool recursive = false}) => _file.deleteSync();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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
  Future<FileSystemEntity> delete({bool recursive = false}) => _file.delete();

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

  test('a full disk leaves the old file and no half one', () async {
    final file = File('${root.path}/a.typ')..writeAsStringSync('old text');
    for (final write in <FutureOr<void> Function()>[
      () => writeFileAtomic(file, List.filled(100, 65)),
      () => writeFileAtomicSync(file, List.filled(100, 65)),
      () => LocalVaultStorage(root).writeText('a.typ', 'new text'),
    ]) {
      await expectLater(
        IOOverrides.runWithIOOverrides(() async => write(), _FullDisk(3)),
        throwsA(isA<FileSystemException>()),
      );
      expect(file.readAsStringSync(), 'old text');
      expect(
        root.listSync(recursive: true).where((f) => f.path.endsWith('.tmp')),
        isEmpty,
      );
    }
  });

  test('a writer killed at any moment leaves a whole file', () async {
    final file = File('${root.path}/a.typ');
    final script = '${root.path}/writer.dill';
    final built = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'kernel',
      'test/support/kill_writer.dart',
      '-o',
      script,
    ]);
    expect(built.exitCode, 0, reason: '${built.stderr}');
    for (var round = 0; round < 12; round++) {
      final writer = await Process.start(Platform.resolvedExecutable, [
        script,
        file.path,
      ]);
      await writer.stdout.first;
      await Future<void>.delayed(Duration(milliseconds: round * 7));
      writer.kill(ProcessSignal.sigkill);
      await writer.exitCode;
      final bytes = file.readAsBytesSync();
      expect(bytes, hasLength(2 << 20));
      expect(bytes.toSet(), hasLength(1), reason: 'two writes in one file');
    }
  });

  test(
    'only the user can read a secret file, and not before that is set',
    () async {
      final file = File('${root.path}/keys.json');
      await writeFileAtomic(file, [65], ownerOnly: true);
      expect(file.statSync().mode & 0x1ff, 0x180);
      await expectLater(
        writeFileAtomic(
          file,
          [66],
          ownerOnly: true,
          runProcess: (_, _) async => ProcessResult(0, 1, '', 'denied'),
        ),
        throwsA(isA<ProcessException>()),
      );
      expect(file.readAsStringSync(), 'A');
      expect(root.listSync(), hasLength(1));
    },
    testOn: '!windows',
  );
}
