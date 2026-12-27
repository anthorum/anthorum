import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';
import '../support/busy_storage.dart';

void main() {
  Future<LocalVaultStorage> madeUpSpace() async {
    final folder = await Directory.systemTemp.createTemp('drops');
    addTearDown(() => folder.delete(recursive: true));
    return LocalVaultStorage(folder);
  }

  final bytes = Uint8List.fromList([1, 2, 3]);

  test('a sent file gets a name every device takes', () {
    for (final name in [
      'Gravação 1.m4a',
      'Снимок экрана.png',
      '../evil.png',
      '.hidden.jpg',
      '${'a' * 300}.PNG',
    ]) {
      final sent = dropSendName(name, bytes);
      expect(dropFileName(sent), sent, reason: name);
      expect(dropSendName(name, bytes), sent);
    }
    // Two phones' "image.jpg" are two files.
    expect(
      dropSendName('image.jpg', bytes),
      isNot(dropSendName('image.jpg', Uint8List.fromList([4]))),
    );
    expect(dropFileName(dropSendName('a.sh', bytes)), isNull);
  });

  test('a note shows the recording it was made from', () async {
    final space = await madeUpSpace();
    await keepSentDrop(space, 'Voice-1.M4A', bytes);
    await keepSentDrop(space, 'a.sh', bytes);
    expect(await space.exists('$dropResultsDir/a.sh'), isFalse);
    const note = '#import "/_system/anthorum.typ" as anthorum\n';
    await importDropResults(space, {'Voice-1.typ': note, 'b.typ': note});
    expect(
      await space.readText('$dropResultsDir/Voice-1.typ'),
      '$note\n#anthorum.attachment("/$dropResultsDir/Voice-1.M4A", '
      'kind: "audio")[Recording]\n',
    );
    expect(await space.readText('$dropResultsDir/b.typ'), note);
  });

  test('a deleted note stays deleted, until its file is sent again', () async {
    final space = await madeUpSpace();
    const results = {'a.typ': 'text'};
    expect(await importDropResults(space, results), hasLength(1));
    await space.delete('$dropResultsDir/a.typ');
    expect(await importDropResults(space, results), isEmpty);
    await keepSentDrop(space, 'a.png', Uint8List.fromList([1]));
    expect(await importDropResults(space, results), hasLength(1));
  });

  test('a note replaces the one that said "Not read"', () async {
    final space = await madeUpSpace();
    const failed =
        '#show: tylog.note.with(\n  title: "Not read: a",\n)\n\n'
        'This file could not be read: no\n';
    await importDropResults(space, {'a.typ': failed, 'b.typ': failed});
    await space.writeText('$dropResultsDir/b.typ', '$failed\nMy own words');
    expect(await importDropResults(space, {'a.typ': 'read', 'b.typ': 'read'}), [
      '$dropResultsDir/a.typ',
    ]);
    expect(await space.readText('$dropResultsDir/a.typ'), 'read');
  });

  test('the notes that came back are in the index', () async {
    final folder = await Directory.systemTemp.createTemp('drops');
    addTearDown(() => folder.delete(recursive: true));
    final space = LocalVaultStorage(folder);
    await space.createDirectory('_system');
    await importDropResults(space, {
      'Voice-1.typ':
          '#import "/_system/tylog.typ" as tylog\n\n'
          '#show: tylog.note.with(\n  id: "drop-voice-1",\n'
          '  title: "Voice",\n  kind: "note",\n)\n\nWe meet on Friday.\n',
    });
    final index = await scanVaultStorage(space);
    expect(index.notes.map((n) => n.path), ['$dropResultsDir/Voice-1.typ']);
  });

  test('words written while a result is fetched stay', () async {
    final folder = await Directory.systemTemp.createTemp('drops');
    addTearDown(() => folder.delete(recursive: true));
    const failed =
        '#show: tylog.note.with(\n  title: "Not read: a",\n)\n\n'
        'This file could not be read: no\n';
    final space = BusyStorage(
      folder,
      '$dropResultsDir/a.typ',
      (now) => '$now\nMy own words',
    )..saved = Future.value();
    await importDropResults(space, {'a.typ': failed});
    space.saved = null;
    await importDropResults(space, {'a.typ': 'read'});
    await space.saved;
    expect(
      await space.readText('$dropResultsDir/a.typ'),
      contains('My own words'),
    );
  });
}
