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
    expect(entries.keys, containsAll(['notes', 'notes/a b.typ', 'assets/empty']));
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
}
