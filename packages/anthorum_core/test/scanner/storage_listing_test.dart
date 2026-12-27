import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

void main() {
  test('recursive listing keeps paths, kinds, sizes and times', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_list_');
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/notes/a b.typ').create(recursive: true);
    await File('${dir.path}/notes/a b.typ').writeAsString('hello');
    await Directory('${dir.path}/assets/empty').create(recursive: true);
    final storage = LocalVaultStorage(dir);
    final entries = {
      for (final e in await storage.list(recursive: true)) e.path: e,
    };
    expect(
      entries.keys,
      containsAll(['notes', 'notes/a b.typ', 'assets/empty']),
    );
    final note = entries['notes/a b.typ']!;
    expect(note.isDirectory, isFalse);
    expect(note.size, 5);
    expect(
      note.modified,
      (await File('${dir.path}/notes/a b.typ').stat()).modified,
    );
    expect(entries['assets/empty']!.isDirectory, isTrue);
    expect(entries['assets/empty']!.size, isNull);
  });

  test('a listing past one block keeps every entry once', () async {
    final dir = await Directory.systemTemp.createTemp('anthorum_list_');
    addTearDown(() => dir.delete(recursive: true));
    for (var i = 0; i < ChunkedList.chunkSize + 10; i++) {
      final file = File('${dir.path}/notes/${i % 7}/n$i.typ');
      if (i < 7) file.parent.createSync(recursive: true);
      file.writeAsStringSync('$i');
    }
    final entries = await LocalVaultStorage(dir).list(recursive: true);
    expect(entries, isA<ChunkedList<VaultStorageEntry>>());
    expect(entries.length, ChunkedList.chunkSize + 10 + 8);
    expect(entries.map((e) => e.path).toSet(), hasLength(entries.length));
  });

  test('ChunkedList behaves like a list across block edges', () {
    const n = ChunkedList.chunkSize * 2 + 5;
    final plain = [for (var i = 0; i < n; i++) (i * 7919) % n];
    final chunked = ChunkedList.of(plain);
    expect(chunked, plain);
    chunked.sort();
    plain.sort();
    expect(chunked, plain);
    chunked.removeWhere((e) => e.isEven);
    plain.removeWhere((e) => e.isEven);
    expect(chunked, plain);
    chunked
      ..insert(3, -1)
      ..removeAt(0)
      ..addAll(chunked);
    plain
      ..insert(3, -1)
      ..removeAt(0)
      ..addAll([...plain]);
    expect(chunked, plain);
    chunked.length = ChunkedList.chunkSize;
    expect(chunked, plain.sublist(0, ChunkedList.chunkSize));
    chunked.add(9);
    expect(chunked.last, 9);
    chunked.clear();
    expect(chunked, isEmpty);
    expect(() => chunked[0], throwsRangeError);
  });

  test('a path with a slash at the end lists the same', () async {
    final root = await Directory.systemTemp.createTemp('listing-slash');
    addTearDown(() => root.delete(recursive: true));
    await File('${root.path}/notes/a.typ').create(recursive: true);
    final slashed = Directory('${root.path}/');
    final storage = LocalVaultStorage(slashed);
    for (final recursive in [true, false]) {
      final paths = await storage.list(path: 'notes', recursive: recursive);
      expect(paths.map((e) => e.path), ['notes/a.typ']);
      final top = await storage.list(recursive: recursive);
      expect(top.map((e) => e.path), contains('notes'));
    }
    expect(storage.syncIdentity, LocalVaultStorage(root).syncIdentity);
    expect((await readRepoDirectory(slashed)).$1.keys, ['notes/a.typ']);
  });

  test('a disk itself keeps its slash', () {
    expect(withoutEndSlash(Directory('/')).path, '/');
    expect(withoutEndSlash(Directory('/a//')).path, '/a');
  }, testOn: '!windows');
}
