import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

// GF.3c: a note that arrives with an id another note holds gets its own id
// at the next index build, whichever way it came in.

String _note(String id, String title, [String body = '']) =>
    '#import "/_system/tylog.typ" as tylog\n'
    '#show: tylog.note.with(id: "$id", title: "$title")\n= $title\n$body';

Future<(LocalVaultStorage, Directory)> _vault() async {
  final dir = await Directory.systemTemp.createTemp('duplicate_ids_');
  addTearDown(() => dir.delete(recursive: true));
  return (LocalVaultStorage(dir), dir);
}

Future<VaultIndex> _index(VaultStorage storage) async =>
    VaultMaintenance(storage, publishDonor: false).buildIndex();

void main() {
  test('a copied note gets the next free id and shows in Incoming', () async {
    final (storage, _) = await _vault();
    final original = _note('x', 'X', 'Links: #tylog.ref-note("y")[Y]\n');
    await storage.writeText('notes/x.typ', original);
    await storage.writeText('notes/y.typ', _note('y', 'Y'));
    await storage.writeText('notes/z.typ', _note('z', 'Z', '[[x]]\n'));
    await _index(storage);
    // A Finder copy, then a sync keep-both copy under another name.
    await storage.writeText('notes/x 2.typ', original);
    await storage.writeText('notes/x (conflicted copy).typ', original);
    final index = await _index(storage);

    expect(await storage.readText('notes/x.typ'), original);
    expect(sharedNoteIds(index.notes), isEmpty);
    final copy = index.notesByPath['notes/x 2.typ']!;
    expect(copy.id, 'x-2');
    expect(attentionOf(copy), 'new');
    expect(
      copy.properties['attention_reason'],
      'Had the id x of notes/x.typ; now x-2',
    );
    expect(index.notesByPath['notes/x (conflicted copy).typ']!.id, 'x-3');
    // Only the header changed; links still reach the note that kept the id.
    expect(
      await storage.readText('notes/x 2.typ'),
      contains('Links: #tylog.ref-note("y")[Y]'),
    );
    expect(index.backlinksByTarget['notes/x.typ'], ['notes/z.typ']);
    // The next build finds nothing left to do.
    final before = await storage.readText('notes/x 2.typ');
    await _index(storage);
    expect(await storage.readText('notes/x 2.typ'), before);
  });

  test('every device gives the same note the same new id', () async {
    final results = <String>[];
    for (final order in [
      ['notes/b.typ', 'notes/a.typ'],
      ['notes/a.typ', 'notes/b.typ'],
    ]) {
      final (storage, _) = await _vault();
      for (final path in order) {
        await storage.writeText(path, _note('same', 'Same'));
      }
      await _index(storage);
      results.add(
        '${await storage.readText('notes/a.typ')}'
        '${await storage.readText('notes/b.typ')}',
      );
    }
    expect(results[0], results[1]);
    expect(results[0], contains('id: "same-2"'));
  });

  test('notes that are not ours to rewrite stay and are reported', () async {
    final (storage, dir) = await _vault();
    await storage.writeText('notes/x.typ', _note('x', 'X'));
    await storage.writeText('notes/x copy.typ', _note('x', 'X'));
    await storage.writeText('ext/shared/x.typ', _note('e', 'E'));
    await storage.writeText('notes/e.typ', _note('e', 'E'));
    // A group keep-both copy waits for a choice: taking it would carry a
    // new id over the original.
    await storage.writeText(
      '_system/group/conflicts.json',
      jsonEncode({
        'notes/x copy.typ': {'of': 'notes/x.typ', 'from': 'ana'},
      }),
    );
    final index = await _index(storage);
    expect(index.notesByPath['notes/x copy.typ']!.id, 'x');
    expect(index.notesByPath['ext/shared/x.typ']?.id, anyOf(isNull, 'e'));
    expect(sharedNoteIds(index.notes)['x'], [
      'notes/x.typ',
      'notes/x copy.typ',
    ]);
    final report = await validatePkmsStorage(LocalVaultStorage(dir), index);
    expect(
      report.problems.where((p) => p.code == 'duplicate-note-id'),
      isNotEmpty,
    );
    // A read-only vault is never written.
    expect(
      await giveDuplicateIdsNewIds(ReadOnlyVaultStorage(storage), index),
      isEmpty,
    );
  });

  test(
    'a note edited after the scan read it waits for the next scan',
    () async {
      final (storage, _) = await _vault();
      await storage.writeText('notes/a.typ', _note('a', 'A'));
      await storage.writeText('notes/aa.typ', _note('a', 'A'));
      final index = await scanVaultStorage(storage);
      await storage.writeText('notes/aa.typ', _note('a', 'A', 'typed\n'));
      expect(index.notesByPath['notes/aa.typ']!.contentHash, isNotNull);
      expect(await giveDuplicateIdsNewIds(storage, index), isEmpty);
    },
  );
}
