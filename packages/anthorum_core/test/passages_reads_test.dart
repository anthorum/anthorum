// CON.5: looking for a note that is gone must not read the whole vault. The
// vault is made up.
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

String page(String id) =>
    '#show: tylog.note.with(id: "$id", title: "$id", kind: "note")\n\nText.\n';

class _Counting extends LocalVaultStorage {
  _Counting(super.root);

  final read = <String>[];
  var lists = 0;

  @override
  Future<Uint8List> readBytes(String path) {
    if (path.startsWith('notes/')) read.add(path);
    return super.readBytes(path);
  }

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) {
    if (path.isEmpty) lists++;
    return super.list(path: path, recursive: recursive);
  }
}

void main() {
  late Directory vault;
  late _Counting storage;
  late VaultIndex index;

  setUp(() async {
    vault = await Directory.systemTemp.createTemp('passages_reads');
    addTearDown(() => vault.delete(recursive: true));
    storage = _Counting(vault);
    await storage.createDirectory('notes');
    for (final id in ['a', 'b', 'c']) {
      await storage.writeText('notes/$id.typ', page(id));
    }
    index = await scanVaultStorage(storage);
    await storage.createDirectory('_index');
    await storage.writeBytes(
      AnthorumVaultPaths.index,
      encodeVaultIndexBytes(index),
    );
    storage.read.clear();
    storage.lists = 0;
  });

  test('a deleted note: no unchanged note is read', () async {
    expect(await readNotesById(storage, {'gone'}), isEmpty);
    expect(storage.read, isEmpty);
  });

  test('a note newer than the saved index is found', () async {
    await storage.writeText('notes/new.typ', page('new'));
    expect((await readNotesById(storage, {'new'})).keys, ['new']);
    expect(storage.read, ['notes/new.typ']);
  });

  test('a file that got another id since the saved index is found', () async {
    await storage.writeText('notes/a.typ', page('z'));
    await File(
      '${vault.path}/notes/a.typ',
    ).setLastModified(DateTime.now().add(const Duration(seconds: 5)));
    expect((await readNotesById(storage, {'z', 'gone'})).keys, ['z']);
    expect(storage.read, ['notes/a.typ']);
    // Asked under its old id, the file itself has the last word.
    expect(await readNotesById(storage, {'a'}), isEmpty);
  });

  test('right after a scan the vault is not even listed', () async {
    final found = await readNotesById(storage, {'b', 'gone'}, scanned: index);
    expect(found.keys, ['b']);
    expect(storage.read, ['notes/b.typ']);
    expect(storage.lists, 0);
  });
}
