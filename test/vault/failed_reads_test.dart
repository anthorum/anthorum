// A file that is there and can't be read now is not a missing one: nothing is
// written over it, and it is told or read again.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/audio/transcript_jobs.dart';
import 'package:anthorum/free_asset.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/nextcloud_sync/vault_hint.dart';
import 'package:anthorum/review_queue.dart';
import 'package:anthorum/thesis/project_bibliography.dart';
import 'package:anthorum/unsaved_text.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_lock.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_digitisation/src/scan_keep.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../packages/anthorum_core/test/support/unread_storage.dart';
import '../support/temp_dir.dart';

void main() {
  late Directory root;
  late UnreadStorage storage;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('failed-reads-');
    addTearDown(() => deleteTempDir(root));
    storage = UnreadStorage(root);
  });
  final inUse = throwsA(isA<FileSystemException>());

  test('a transcription job is not queued over the one there', () async {
    const audio = 'assets/a.m4a', note = 'notes/a.typ';
    final path = transcriptJobPath(audio);
    await storage.createDirectory('_system/jobs/transcripts');
    await storage.writeText(path, '{"status":"done"}');
    storage.unread = (_) => true;
    await expectLater(
      enqueueTranscript(storage, audioPath: audio, notePath: note),
      inUse,
    );
    await expectLater(
      enqueueTranslation(
        storage,
        audioPath: audio,
        notePath: note,
        target: 'en',
        sourceLang: 'pt',
      ),
      completes,
      reason: 'there is no such job yet',
    );
    storage.unread = (_) => false;
    expect(await transcriptJobStatus(storage, audio), 'done');
  });

  test('a lock that was in use for a moment is still a lock', () async {
    expect(await VaultLock.acquire(storage, 'service'), isTrue);
    var reads = 0;
    storage.unread = (path) => path == VaultLock.path && reads++ == 0;
    expect(await VaultLock.heldByOther(storage, 'ui'), isTrue);
    // One that can't be read for good holds up nothing.
    storage.unread = (path) => path == VaultLock.path;
    expect(await VaultLock.heldByOther(storage, 'ui'), isFalse);
  });

  test('the server another device wrote down stays', () async {
    const cloud = NextcloudConfig(
      serverUrl: 'https://cloud.example.org',
      username: 'sample',
      password: 'x',
      remoteFolder: 'Anthorum',
    );
    await writeNextcloudHint(storage, cloud, deviceName: 'Tablet');
    final before = await storage.readText(nextcloudHintPath);
    storage.unread = (path) => path == nextcloudHintPath;
    expect(
      await writeNextcloudHint(storage, cloud, deviceName: 'Laptop'),
      isFalse,
    );
    storage.unread = (_) => false;
    expect(await storage.readText(nextcloudHintPath), before);
  });

  test('a draft that was not read is told, the others show', () async {
    const dir = '_system/enrich/fill';
    await storage.createDirectory(dir);
    for (final name in ['a', 'b']) {
      await storage.writeText(
        '$dir/$name.json',
        jsonEncode({'note': 'notes/$name.typ', 'title': name}),
      );
    }
    storage.unread = (path) => path.endsWith('/a.json');
    var unread = 0;
    final drafts = await loadFillDrafts(
      storage,
      const [],
      onUnreadable: () => unread++,
    );
    expect([for (final draft in drafts) draft.title], ['b']);
    expect(unread, 1);
  });

  test('one project’s references don’t hide the other’s', () async {
    await storage.writeText(
      kTypstProjectsPath,
      '[{"root":"projects/a","main":"main.typ"},'
      '{"root":"projects/b","main":"main.typ"}]',
    );
    for (final name in ['a', 'b']) {
      await storage.writeText('projects/$name/references.bib', '@book{$name}');
    }
    storage.unread = (path) => path == 'projects/a/references.bib';
    var unread = 0;
    expect(await loadProjectBibliographies(storage, onUnread: () => unread++), {
      'projects/b/references.bib': '@book{b}',
    });
    expect(unread, 1);
    storage.unread = (path) => path == kTypstProjectsPath;
    await loadProjectBibliographies(storage, onUnread: () => unread++);
    expect(unread, 2, reason: 'the list of projects itself');
  });

  test('text kept for a page is told when it can’t be read', () async {
    final folder = Directory('${root.path}/unsaved')..createSync();
    UnsavedTextStore(
      folder,
    ).keep('home', (path: 'notes/a.typ', text: 'a', known: const []));
    final file = folder.listSync().single as File;
    // Neither readable as text nor missing.
    file.writeAsBytesSync([0xff, 0xfe, 0xff]);
    var unread = 0;
    expect(
      await UnsavedTextStore(folder).left('home', onUnread: () => unread++),
      isEmpty,
    );
    expect((unread, file.existsSync()), (1, true));
  });

  test('a scan’s draft that was not read is not replaced', () async {
    final archive = ScanArchive(storage);
    final forms = await archive.createCollection('Forms');
    final scan = await archive.addScan(
      forms,
      original: Uint8List.fromList([1]),
      page: Uint8List.fromList([2]),
      source: 'a.jpg',
    );
    await archive.summariesSaved;
    await ScanKeep(storage).keepDraft(scan, {'name': 'Example'});

    ScanKeep.newRun(); // The next start of the app.
    final later = UnreadStorage(root)
      ..unread = (path) => path.endsWith('.draft.json');
    final keep = ScanKeep(later);
    expect(await keep.draft(scan), isEmpty);
    expect(await keep.keepDraft(scan, {'number': '1'}), isFalse);
    expect(await keep.keepDraft(scan, const {}), isFalse);
    // The scan opened again in the same run.
    final again = ScanKeep(later);
    await again.draft(scan);
    expect(await again.keepDraft(scan, {'number': '2'}), isFalse);
    // It can be read now: both are there, and typing is kept again.
    final readable = ScanKeep(UnreadStorage(root));
    final both = {'name': 'Example', 'number': '2'};
    expect(await readable.draft(scan), both);
    ScanKeep.newRun(); // Closed without another word.
    expect(await ScanKeep(UnreadStorage(root)).draft(scan), both);
    ScanKeep.newRun();
    expect(await ScanKeep(UnreadStorage(root)).draft(scan), both);

    // Marked reviewed: the old words must not come back over it.
    ScanKeep.newRun();
    final last = ScanKeep(later);
    expect(await last.draft(scan), isEmpty);
    expect(await last.keepDraft(scan, const {}, reviewed: true), isTrue);
    ScanKeep.newRun();
    expect(await ScanKeep(UnreadStorage(root)).draft(scan), isEmpty);
  });

  test('words typed while a draft is read again stay', () async {
    final archive = ScanArchive(storage);
    final forms = await archive.createCollection('Forms');
    final scan = await archive.addScan(
      forms,
      original: Uint8List.fromList([1]),
      page: Uint8List.fromList([2]),
    );
    await archive.summariesSaved;
    await ScanKeep(storage).keepDraft(scan, {'name': 'Example'});
    ScanKeep.newRun();
    final later = UnreadStorage(root)
      ..unread = (path) => path.endsWith('.draft.json');
    final keep = ScanKeep(later);
    await keep.draft(scan);
    expect(keep.unread(scan), isTrue);
    await keep.keepDraft(scan, {'number': '1'});
    later.unread = (_) => false;
    final read = keep.draft(scan);
    await keep.keepDraft(scan, {'number': '12'});
    expect(await read, {'name': 'Example', 'number': '12'});
    expect(keep.unread(scan), isFalse);
    ScanKeep.newRun();
  });

  test('a question just made is not taken for a settled one', () async {
    final vault = Vault(root);
    await vault.ensureCreated();
    const path = 'notes/a.typ';
    await vault.storage.writeText(path, 'outside');
    await createSyncConflict(
      vault,
      path,
      localBytes: utf8.encode('typed'),
      remoteBytes: utf8.encode('outside'),
      local: true,
    );
    // The page is written over a moment later.
    expect(await loadSyncConflicts(vault), hasLength(1));
  });

  test('a picture never takes the name of another one', () async {
    Uint8List bytes(int n) => Uint8List.fromList([n]);
    String name(int n) => numberedPath('assets/cover.jpg', n);
    final paths = await Future.wait([
      for (final n in [1, 2, 1]) writeFreeAsset(storage, name, bytes(n)),
    ]);
    expect(paths, [
      'assets/cover.jpg',
      'assets/cover-2.jpg',
      'assets/cover.jpg',
    ]);
    expect(await storage.readBytes('assets/cover-2.jpg'), [2]);
    expect(numberedPath('assets/v1.2/cover', 2), 'assets/v1.2/cover-2');
  });
}
