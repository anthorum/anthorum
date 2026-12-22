import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

// Stage 3 check (narrowed): only what the deciding decision settles.

String _note(String id, String title, [String body = '']) =>
    '#import "/_system/tylog.typ" as tylog\n'
    '#show: tylog.note.with(id: "$id", title: "$title")\n= $title\n$body';

void main() {
  test('a note that arrives with a taken id gets a new id', () async {
    final dir = await Directory.systemTemp.createTemp('pilot_ids_');
    addTearDown(() => dir.delete(recursive: true));
    final storage = LocalVaultStorage(dir);
    Future<VaultIndex> index() =>
        VaultMaintenance(storage, publishDonor: false).buildIndex();
    final original = _note('x', 'X', 'Body.\n');
    await storage.writeText('notes/x.typ', original);
    await storage.writeText('notes/y.typ', _note('y', 'Y'));
    await index();
    await storage.writeText('notes/x 2.typ', original);
    await storage.writeText('notes/x (conflicted copy).typ', original);
    final built = await index();
    // The older note keeps its id and its bytes.
    expect(await storage.readText('notes/x.typ'), original);
    expect(built.notesByPath['notes/x.typ']!.id, 'x');
    // Each copy gets the next free suffix and shows in Incoming.
    final copy = built.notesByPath['notes/x 2.typ']!;
    expect(copy.id, 'x-2');
    expect(attentionOf(copy), 'new');
    expect(built.notesByPath['notes/x (conflicted copy).typ']!.id, 'x-3');
  });
}
