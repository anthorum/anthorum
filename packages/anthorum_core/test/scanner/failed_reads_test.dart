// A file that can't be read now is not an empty one: what is in it stays.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:test/test.dart';

import '../support/unread_storage.dart';

void main() {
  late UnreadStorage storage;
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('failed-reads-');
    addTearDown(() => dir.delete(recursive: true));
    storage = UnreadStorage(dir);
  });

  final inUse = throwsA(isA<FileSystemException>());

  test('the suggestions of the other days in a file stay', () async {
    await writeEnrichRecord(storage, 'daily/a.typ', {'n': 1});
    storage.unread = (path) => path == enrichBundlePath('daily/a.typ');
    await expectLater(
      writeEnrichRecord(storage, 'daily/b.typ', {'n': 2}),
      inUse,
    );
    await expectLater(removeEnrichRecord(storage, 'daily/b.typ'), inUse);
    storage.unread = (_) => false;
    expect(await readEnrichRecord(storage, 'daily/a.typ'), {'n': 1});
  });

  test('two days written at once are both in the file', () async {
    await Future.wait([
      for (var n = 0; n < 5; n++)
        writeEnrichRecord(storage, 'daily/$n.typ', {'n': n}),
    ]);
    expect(await loadAllEnrichRecords(storage), hasLength(5));
  });

  test('an old suggestion file that was not read is not deleted', () async {
    final old = enrichMentionsPath('daily/a.typ');
    await storage.createDirectory(old.substring(0, old.lastIndexOf('/')));
    await storage.writeText(old, '{"n": 1}');
    storage.unread = (path) => path == old;
    expect(await bundleEnrichRecords(storage), 0);
    storage.unread = (_) => false;
    expect(await storage.exists(old), isTrue);
    expect(await bundleEnrichRecords(storage), 1);
    expect(await readEnrichRecord(storage, 'daily/a.typ'), {'n': 1});
  });

  test('who loads all suggestions hears that some miss', () async {
    await writeEnrichRecord(storage, 'daily/a.typ', {'n': 1});
    storage.unread = (_) => true;
    var unread = 0;
    await loadAllEnrichRecords(storage, onUnread: () => unread++);
    expect(unread, 1);
  });

  test('the lines skipped before are not an empty list', () async {
    await storage.createDirectory(enrichSkippedDir);
    await storage.writeText('$enrichSkippedDir/mac.json', '{"a.typ":["x"]}');
    storage.unread = (_) => true;
    await expectLater(EnrichSkipped.load(storage, 'mac'), inUse);
    storage.unread = (_) => false;
    final now = EnrichSkipped()..skip('b.typ', 'y');
    now.addBefore(await EnrichSkipped.load(storage, 'mac'));
    expect(now.notes, {
      'a.typ': {'x'},
      'b.typ': {'y'},
    });
    expect((await EnrichSkipped.load(storage, 'phone')).notes, isEmpty);
  });

  test('extensions are not off because the file was in use', () async {
    await writeExtensionChoice(storage, 'dev', true);
    storage.unread = (_) => true;
    expect(await readExtensionChoices(storage), isEmpty);
    await expectLater(readExtensionChoices(storage, orThrow: true), inUse);
    storage.unread = (_) => false;
    await storage.writeText(extensionSettingsPath, 'damaged');
    expect(await readExtensionChoices(storage, orThrow: true), isEmpty);
  });

  test('the check after a deletion names what it could not read', () async {
    await storage.writeText('notes/a.typ', '#anthorum.note(id: "a")\nSecret.');
    await storage.writeText('notes/b.typ', 'Other.');
    await storage.createDirectory(correctionsDir);
    await storage.writeText(
      '$correctionsDir/x.jsonl',
      '${jsonEncode({
        'at': '2026-12-01',
        'device': 'mac',
        'deleted': 'gone',
        'path': 'notes/gone.typ',
        'passages': ['0' * 64],
      })}\n',
    );
    final unread = <String>[];
    storage.unread = (path) => path == 'notes/b.typ';
    await correctionLeftovers(storage, onUnread: unread.add);
    expect(unread, ['notes/b.typ']);
    expect(
      await correctionsReport(storage),
      contains('not checked: notes/b.typ'),
    );
    expect(
      await correctionsReport(storage, leftovers: const [], notRead: unread),
      contains('not checked: notes/b.typ'),
    );
  });

  test('a record of a scan that was not read is not replaced', () async {
    final archive = ScanArchive(storage);
    final forms = await archive.createCollection('Forms');
    final scan = await archive.addScan(
      forms,
      original: Uint8List.fromList([1]),
      page: Uint8List.fromList([2]),
      source: 'a.jpg',
    );
    final path = scanRecordPath(forms.id, scan.id);
    final before = await storage.readText(path);
    storage.unread = (p) => p == path;
    await expectLater(archive.setSkip(scan, 'blank'), inUse);
    storage.unread = (_) => false;
    expect(await storage.readText(path), before);
    await archive.summariesSaved;
  });

  test('a stored scan that was not read is not made anew', () async {
    final archive = ScanArchive(storage);
    final forms = await archive.createCollection('Forms');
    final page = Uint8List.fromList([1]);
    final scan = await archive.addScan(forms, original: page, page: page);
    final path = scanRecordPath(forms.id, scan.id);
    await storage.writeText(path, '{"damaged":');
    await expectLater(
      archive.addScan(forms, original: page, page: page, id: scan.id),
      throwsA(isA<Exception>()),
    );
    expect(await storage.readText(path), '{"damaged":');
    await archive.summariesSaved;
  });

  test('a template that was not read is told', () async {
    await storage.createDirectory('$templatesDir/iade');
    await storage.writeText(
      '$templatesDir/iade/template.json',
      '{"name":"IADE","main":"main.typ"}',
    );
    storage.unread = (_) => true;
    var unread = 0;
    expect(
      await listDocumentTemplates(storage, onUnread: () => unread++),
      isEmpty,
    );
    expect(unread, 1);
    // One that is there but no template.
    storage.unread = (_) => false;
    await storage.writeText('$templatesDir/iade/template.json', '{"name":5}');
    await listDocumentTemplates(storage, onUnread: () => unread++);
    expect(unread, 2);
  });
}
