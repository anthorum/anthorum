import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

/// A note with bytes that are no text (a bad disk, another program) stopped
/// the index of the whole vault: "FormatException: Invalid UTF-8 byte".
void main() {
  late Directory root;
  late LocalVaultStorage storage;
  final damaged = [
    ...utf8.encode(
      '#import "/_system/anthorum.typ" as anthorum\n\n'
      '#show: anthorum.note.with(id: "bad", title: "Bad")\n\n'
      '#anthorum.task(id: "t", text: "Still here", status: "todo")\n',
    ),
    0xff,
    0xfe,
    0xc3,
    0x28,
    ...utf8.encode('\nand the rest\n'),
  ];

  setUp(() async {
    root = await Directory.systemTemp.createTemp('scan-damaged-');
    storage = LocalVaultStorage(root);
    await storage.writeText('notes/good.typ', 'A good note.\n');
    // Past the app, which refuses to write such a note.
    await File('${root.path}/notes/bad.typ').writeAsBytes(damaged);
  });

  tearDown(() => root.delete(recursive: true));

  test('one damaged note does not stop the index', () async {
    final index = await scanVaultStorage(storage);
    expect(
      index.notes.map((note) => note.path),
      containsAll(['notes/good.typ', 'notes/bad.typ']),
    );
    // Reading never repairs the file: its bytes may be all that is left.
    expect(await storage.readBytes('notes/bad.typ'), damaged);

    final again = await scanVaultStorage(storage, previous: index);
    expect(again.notes, hasLength(index.notes.length));
  });
}
