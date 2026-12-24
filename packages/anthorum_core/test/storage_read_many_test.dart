import 'dart:io';

import 'package:anthorum_core/storage.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('read_many_');
    addTearDown(() => root.delete(recursive: true));
    await Directory('${root.path}/data').create();
    for (var i = 0; i < 600; i++) {
      File('${root.path}/data/$i.csv').writeAsStringSync('é' * (i % 7));
    }
  });

  final paths = [for (var i = 599; i >= 0; i--) 'data/$i.csv'];

  test('reads many files in the asked order, empty ones too', () async {
    final storage = LocalVaultStorage(root);
    for (final reader in <VaultStorage>[
      storage,
      ReadOnlyVaultStorage(storage),
      CompositeVaultStorage(storage, const {}),
    ]) {
      for (final asked in [paths, paths.take(5).toList(), const <String>[]]) {
        final read = await reader.readMany(asked);
        expect(read, hasLength(asked.length));
        for (var i = 0; i < asked.length; i++) {
          expect(read[i], await storage.readBytes(asked[i]));
        }
      }
    }
  });

  test('a mounted vault is read through its own storage', () async {
    final other = await Directory.systemTemp.createTemp('read_many_ext_');
    addTearDown(() => other.delete(recursive: true));
    File('${other.path}/a.csv').writeAsStringSync('mounted');
    final storage = CompositeVaultStorage(LocalVaultStorage(root), {
      'other': LocalVaultStorage(other),
    });
    final read = await storage.readMany([...paths, 'ext/other/a.csv']);
    expect(String.fromCharCodes(read.last), 'mounted');
    expect(read, hasLength(601));
  });

  test('a missing file fails, few or many', () async {
    final storage = LocalVaultStorage(root);
    await expectLater(
      storage.readMany(['data/1.csv', 'data/none.csv']),
      throwsA(isA<FileSystemException>()),
    );
    await expectLater(
      storage.readMany([...paths, 'data/none.csv']),
      throwsA(isA<FileSystemException>()),
    );
  });
}
