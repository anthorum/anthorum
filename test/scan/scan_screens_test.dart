import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_digitisation/src/scan_camera.dart';
import 'package:anthorum_digitisation/src/scan_capture.dart';
import 'package:anthorum_digitisation/src/scan_keep.dart';
import 'package:anthorum_digitisation/src/scan_review.dart';
import 'package:anthorum_digitisation/src/scan_screens.dart';
import 'package:anthorum_digitisation/src/scan_words.dart';
import 'package:anthorum_ui/ds/unsaved_guard.dart';
import 'package:anthorum_ui/widgets/picture_split.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_scan/anthorum_scan.dart'
    show Quad, RgbaImage, ScanResult, encodeJpeg;

import '../support/settle.dart';
import '../support/journal_vault.dart' show MemoryVaultStorage;
import '../support/temp_dir.dart';
import '../support/tick_filter.dart';

/// Files wait in the queue behind a sync that does not end; only the reads
/// for a waiting person get through, as on Android.
class _SyncingStorage extends LocalVaultStorage {
  _SyncingStorage(super.root);

  @override
  Future<Uint8List> readBytes(String path) => Completer<Uint8List>().future;
  @override
  Future<bool> exists(String path) => Completer<bool>().future;
  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) => Completer<List<VaultStorageEntry>>().future;
  @override
  Future<Uint8List> readBytesNow(String path) => super.readBytes(path);
  @override
  Future<bool> existsNow(String path) => super.exists(path);
  @override
  Future<List<VaultStorageEntry>> listNow({
    String path = '',
    bool recursive = false,
  }) => super.list(path: path, recursive: recursive);
}

/// Waits for the summary writes before the temp folder goes. Frames run too:
/// a write a screen started goes on only when the test pumps.
Future<void> _summariesSaved(WidgetTester tester, ScanArchive archive) async {
  var saved = false;
  unawaited(archive.summariesSaved.then((_) => saved = true));
  await settleUntil(tester, () => saved);
  expect(saved, isTrue);
}

class _DraftStorage extends MemoryVaultStorage {
  int draftWrites = 0;
  Completer<void>? gate;
  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    if (path.endsWith('.draft.json')) {
      draftWrites++;
      if (gate != null) await gate!.future;
    }
    await super.writeBytes(path, bytes);
  }
}

void main() {
  test('a collection has a folder name in any alphabet', () async {
    final archive = ScanArchive(MemoryVaultStorage());
    expect(collectionId('Loan forms 2025'), 'loan-forms-2025');
    for (final name in ['Анкеты', '貸出票', 'Φόρμες' * 12, '2025']) {
      final made = await archive.createCollection(name, id: collectionId(name));
      expect(made.name, name);
      expect(await archive.collection(made.id), isNotNull);
    }
    await archive.summariesSaved;
  });

  testWidgets('a new collection without a name asks for one', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: NewCollectionDialog()));
    await tester.tap(find.text('Create'));
    await tester.pump();
    expect(find.text('Give it a name'), findsOneWidget);
  });

  testWidgets('form fields called notes and lines keep what is typed', (
    tester,
  ) async {
    final storage = MemoryVaultStorage();
    final archive = ScanArchive(storage);
    const forms = ScanCollection(
      id: 'own',
      name: 'Own',
      type: 'form',
      fields: [
        ScanFormField(key: 'notes', label: 'Remarks'),
        ScanFormField(key: 'lines', label: 'Things', kind: 'list'),
      ],
    );
    final page = encodeJpeg(RgbaImage(Uint8List(16 * 16 * 4), 16, 16));
    final scan = await archive.addScan(forms, original: page, page: page);
    Future<void> open() async {
      await tester.pumpWidget(
        MaterialApp(
          home: ScanReviewScreen(
            key: UniqueKey(),
            archive: archive,
            collection: forms,
            record: scan,
          ),
        ),
      );
      await settleUntil(
        tester,
        () => find.text('Remarks').evaluate().isNotEmpty,
      );
    }

    await open();
    expect(find.widgetWithText(TextField, 'Notes'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextField, 'Remarks'),
      'left corner torn',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Things, one per line'),
      'Lamp',
    );
    await saveBeforeExit();
    expect(await ScanKeep(storage).draft(scan), {
      'notes': 'left corner torn',
      'lines': 'Lamp',
    });
    await open();
    expect(find.text('left corner torn'), findsOneWidget);
    await tester.tap(find.text('Mark reviewed'));
    await tester.pump();
    await settleUntil(tester, () => scan.status == ScanStatus.reviewed);
    final saved = (await archive.scan('own', scan.id))!.fields;
    expect(saved['notes'], 'left corner torn');
    expect(saved['lines'], ['Lamp']);
    await tester.pumpWidget(const SizedBox());
    await _summariesSaved(tester, archive);
  });

  testWidgets('a note that could not be rewritten is told', (tester) async {
    final storage = MemoryVaultStorage();
    final archive = ScanArchive(storage);
    final forms = await archive.createCollection('Forms');
    final page = encodeJpeg(RgbaImage(Uint8List(16 * 16 * 4), 16, 16));
    final scan = await archive.addScan(forms, original: page, page: page);
    await storage.writeText(scanCollectionRecordPath(forms.id), '{');
    await tester.pumpWidget(
      MaterialApp(
        home: ScanReviewScreen(
          archive: archive,
          collection: forms,
          record: scan,
        ),
      ),
    );
    final name = find.widgetWithText(TextField, 'Name');
    await settleUntil(tester, () => name.evaluate().isNotEmpty);
    await tester.tap(find.text('Mark reviewed'));
    await tester.pump();
    await settleUntil(
      tester,
      () => find.textContaining('is not updated').evaluate().isNotEmpty,
    );
    expect(find.textContaining('is not updated'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await _summariesSaved(tester, archive);
  });

  testWidgets('typing keeps a draft after 400 ms and only when changed', (
    tester,
  ) async {
    final storage = _DraftStorage();
    final archive = ScanArchive(storage);
    final forms = await archive.createCollection('Forms');
    final page = encodeJpeg(RgbaImage(Uint8List(16 * 16 * 4), 16, 16));
    final scan = await archive.addScan(forms, original: page, page: page);
    await tester.pumpWidget(
      MaterialApp(
        home: ScanReviewScreen(
          archive: archive,
          collection: forms,
          record: scan,
        ),
      ),
    );
    final name = find.widgetWithText(TextField, 'Name');
    await settleUntil(tester, () => name.evaluate().isNotEmpty);
    await tester.enterText(name, 'Example');
    await tester.pump(const Duration(milliseconds: 399));
    expect(storage.draftWrites, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(storage.draftWrites, 1);
    expect(await ScanKeep(storage).draft(scan), {'name': 'Example'});
    await saveBeforeExit();
    expect(storage.draftWrites, 1);
    await tester.enterText(name, 'Later');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(storage.draftWrites, 2);
    await archive.summariesSaved;
  });

  testWidgets('marking checked removes a draft whose write is running', (
    tester,
  ) async {
    final storage = _DraftStorage();
    final archive = ScanArchive(storage);
    final forms = await archive.createCollection('Forms');
    final page = encodeJpeg(RgbaImage(Uint8List(16 * 16 * 4), 16, 16));
    final scan = await archive.addScan(forms, original: page, page: page);
    await tester.pumpWidget(
      MaterialApp(
        home: ScanReviewScreen(
          archive: archive,
          collection: forms,
          record: scan,
        ),
      ),
    );
    final name = find.widgetWithText(TextField, 'Name');
    await settleUntil(tester, () => name.evaluate().isNotEmpty);
    storage.gate = Completer<void>();
    await tester.enterText(name, 'Example');
    final writing = saveBeforeExit();
    await tester.pump();
    expect(storage.draftWrites, 1);
    await tester.tap(find.text('Mark reviewed'));
    await tester.pump();
    storage.gate!.complete();
    await writing;
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    final path = '.anthorum/scan-unsaved/${forms.id}/${scan.id}.draft.json';
    expect(await storage.exists(path), isFalse);
    await archive.summariesSaved;
  });

  testWidgets('Digitisation opens while a sync holds the vault', (
    tester,
  ) async {
    late Directory root;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scan-sync');
      final archive = ScanArchive(LocalVaultStorage(root));
      final forms = await archive.createCollection('Forms');
      final page = Uint8List.fromList([1, 2, 3]);
      await archive.addScan(forms, original: page, page: page, source: 'a.jpg');
    });
    await tester.pumpWidget(
      MaterialApp(home: DigitisationScreen(storage: _SyncingStorage(root))),
    );
    await settleUntil(tester, () => find.text('Forms').evaluate().isNotEmpty);
    await tester.tap(find.text('Forms'));
    await tester.pumpAndSettle();
    await settleUntil(tester, () => find.text('a.jpg').evaluate().isNotEmpty);
    expect(find.text('a.jpg'), findsOneWidget);
    // The Digitisation screen made the archive and handed it on.
    final opened = tester.widget<CollectionScreen>(
      find.byType(CollectionScreen),
    );
    await tester.pumpWidget(const SizedBox());
    await _summariesSaved(tester, opened.archive);
    await tester.runAsync(() => root.delete(recursive: true));
  });

  test('item lines round trip', () {
    final lines = linesFromText(
      '2 × Arduino Uno\n3x jumpers\n\nUSB cable\n0 broken\n'
      '9 V battery\n2×LED\n2 xylophones',
    );
    expect(lines, [
      {'text': 'Arduino Uno', 'qty': 2},
      {'text': 'jumpers', 'qty': 3},
      {'text': 'USB cable', 'qty': 1},
      {'text': '0 broken', 'qty': 1},
      {'text': '9 V battery', 'qty': 1},
      {'text': 'LED', 'qty': 2},
      {'text': '2 xylophones', 'qty': 1},
    ]);
    expect(linesToText(lines.take(2).toList()), '2 × Arduino Uno\n3 × jumpers');
    expect(scanCountsLine({}), 'No scans yet');
    expect(
      scanCountsLine({'new': 1, 'skip': 2}),
      '3 scans · 1 new · 2 skipped',
    );
  });

  testWidgets('review takes the reader fields, saves the edits', (
    tester,
  ) async {
    late Directory root;
    late ScanArchive archive;
    late ScanCollection forms;
    late ScanRecord scan;
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final page = encodeJpeg(RgbaImage(Uint8List(16 * 16 * 4), 16, 16));
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scan-review');
      archive = ScanArchive(LocalVaultStorage(Directory('${root.path}/vault')));
      forms = await archive.createCollection('Forms');
      scan = await archive.addScan(forms, original: page, page: page);
      await archive.storage.writeText(
        scanReadingPath(forms.id, scan.id),
        jsonEncode({
          'fields': {
            'name': 'Ana Exampel',
            'lines': [
              {'text': 'Arduino', 'qty': 2},
            ],
          },
        }),
      );
      scan = (await archive.scan(forms.id, scan.id))!;
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ScanReviewScreen(
          archive: archive,
          collection: forms,
          record: scan,
        ),
      ),
    );
    await settleUntil(
      tester,
      () => find.text('Ana Exampel').evaluate().isNotEmpty,
    );
    expect(find.text('2 × Arduino'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Ana Exampel'),
      'Ana Example',
    );
    await tester.pump();
    expect(find.text('Corrected'), findsOneWidget);
    await tester.tap(find.text('Mark reviewed'));
    await settleUntilAsync(
      tester,
      () async =>
          (await archive.scan(forms.id, scan.id))?.status ==
          ScanStatus.reviewed,
    );
    final saved = await tester.runAsync(() => archive.scan(forms.id, scan.id));
    expect(saved!.status, ScanStatus.reviewed);
    expect(saved.fields['name'], 'Ana Example');
    expect(saved.fields['lines'], [
      {'text': 'Arduino', 'qty': 2},
    ]);
    expect(saved.extra['corrections'], {
      'checked': 2,
      'changed': ['name'],
    });
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => deleteTempDir(root));
  });

  // The image jobs run in another isolate, which threw "object is unsendable"
  // when their closure carried the State: the view then loaded for ever.
  testWidgets('the page check finds the page and shows black and white', (
    tester,
  ) async {
    final page = encodeJpeg(
      RgbaImage(Uint8List.fromList(List.filled(64 * 64 * 4, 200)), 64, 64),
    );
    Future<void> waitFor(Finder finder) async {
      await settleUntil(tester, () => finder.evaluate().isNotEmpty);
      expect(finder, findsOneWidget);
    }

    // The photo is drawn scaled (cacheWidth), the black-and-white page is not.
    await tester.pumpWidget(MaterialApp(home: PageCheckScreen(photo: page)));
    await waitFor(
      find.byWidgetPredicate((w) => w is Image && w.image is ResizeImage),
    );
    await tester.tap(find.byTooltip('Black and white'));
    await waitFor(
      find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage),
    );
  });

  testWidgets('hands-free: the found page saves itself, a touch stops it', (
    tester,
  ) async {
    const w = 240, h = 320;
    final pixels = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final inside = x >= 40 && x < 200 && y >= 50 && y < 270;
        final v = inside ? 230 : 60;
        pixels.fillRange((y * w + x) * 4, (y * w + x) * 4 + 3, v);
        pixels[(y * w + x) * 4 + 3] = 255;
      }
    }
    final photo = encodeJpeg(RgbaImage(pixels, w, h));
    Future<void> waitFor(Finder finder) async {
      await settleUntil(tester, () => finder.evaluate().isNotEmpty);
      expect(finder, findsOneWidget);
    }

    PendingScan? saved;
    var popped = false;
    Future<void> open() async {
      popped = false;
      saved = null;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                saved = await Navigator.push<PendingScan>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => PageCheckScreen(
                      photo: photo,
                      autoSave: const Duration(seconds: 3),
                    ),
                  ),
                );
                popped = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await waitFor(find.textContaining('Saving in 3 s'));
    }

    // The countdown runs on the test's clock.
    Future<void> wait(int ms) async {
      for (var i = 0; i < ms ~/ 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await open();
    await wait(1100);
    expect(find.textContaining('Saving in 2 s'), findsOneWidget);
    await wait(2300);
    await tester.pump(const Duration(milliseconds: 400));
    expect(popped, isTrue);
    expect(saved, isNotNull);

    await open();
    await tester.tapAt(const Offset(5, 400));
    await wait(3500);
    expect(popped, isFalse);
    expect(find.text('Check page'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test(
    'the Digitisation switch is an optional built-in, off by default',
    () async {
      final root = await Directory.systemTemp.createTemp('scan-switch');
      addTearDown(() => deleteTempDir(root));
      final storage = LocalVaultStorage(root);
      expect(await extensionEnabled(storage, 'scan'), isFalse);
      await writeExtensionChoice(storage, 'scan', true);
      expect(await extensionEnabled(storage, 'scan'), isTrue);
      expect(optionalBuiltInExtensions['scan'], 'Digitisation');
    },
  );

  testWidgets('Check next walks the scans to check, black and white stays on', (
    tester,
  ) async {
    late Directory root;
    late ScanArchive archive;
    late ScanCollection forms;
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final pixels = Uint8List(64 * 48 * 4)..fillRange(0, 64 * 48 * 4, 200);
    final page = encodeJpeg(RgbaImage(pixels, 64, 48));
    var clock = DateTime(2026, 12, 15, 10);
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scan-queue');
      archive = ScanArchive(
        LocalVaultStorage(Directory('${root.path}/vault')),
        clock: () => clock,
      );
      forms = await archive.createCollection('Forms');
      for (final source in ['first.jpg', 'second.jpg', 'third.jpg']) {
        clock = clock.subtract(const Duration(minutes: 1));
        final scan = await archive.addScan(
          forms,
          original: page,
          page: page,
          source: source,
        );
        if (source == 'third.jpg') continue; // still waiting for the reader
        await archive.storage.writeText(
          scanReadingPath(forms.id, scan.id),
          jsonEncode({
            'fields': {'name': ''},
          }),
        );
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        home: CollectionScreen(archive: archive, collection: forms),
      ),
    );
    await settleUntil(tester, () => tickChip('status').evaluate().isNotEmpty);
    expect(await tickCounts(tester, 'status'), {'Waiting': 1, 'To check': 2});
    await tester.pump(const Duration(seconds: 1)); // the FAB scales in
    await tester.tap(find.text('Check next'));
    await settleUntil(
      tester,
      () => find.textContaining('more to check').evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(seconds: 1)); // the page slides in
    expect(find.widgetWithText(AppBar, 'first.jpg'), findsOneWidget);
    expect(
      find.textContaining(
        'Read, check it · photo 2026-12-15 09:59 · 1 more to check',
      ),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Black and white'));
    await settleUntil(
      tester,
      () => find
          .byKey(const ValueKey('scan-black-and-white'))
          .evaluate()
          .isNotEmpty,
    );
    expect(find.byKey(const ValueKey('scan-black-and-white')), findsOneWidget);

    await tester.tap(find.text('Mark reviewed'));
    await settleUntil(
      tester,
      () => find.widgetWithText(AppBar, 'second.jpg').evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(seconds: 1));
    await settleUntil(
      tester,
      () => find
          .byKey(const ValueKey('scan-black-and-white'))
          .evaluate()
          .isNotEmpty,
    );
    expect(find.textContaining('more to check'), findsNothing);
    expect(
      find.byKey(const ValueKey('scan-black-and-white')),
      findsOneWidget,
      reason: 'still B&W',
    );

    await tester.tap(find.text('Mark reviewed'));
    await settleUntil(
      tester,
      () =>
          find.widgetWithText(AppBar, 'second.jpg').evaluate().isEmpty &&
          tickChip('status').evaluate().isNotEmpty,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(await tickCounts(tester, 'status'), {'Waiting': 1, 'Reviewed': 2});
    expect(
      find.text('Reader right on 0% of fields (2 checked) · 2 with no fix'),
      findsNothing,
      reason: 'empty reader fields are not counted',
    );
    await tester.pumpWidget(const SizedBox());
    await _summariesSaved(tester, archive);
    await tester.runAsync(() => deleteTempDir(root));
  });

  testWidgets('a collection is a list: chips, table, search, view kept', (
    tester,
  ) async {
    late Directory root;
    late ScanArchive archive;
    late ScanCollection forms;
    var clock = DateTime(2026, 12, 15, 10);
    final kept = <String, String>{};
    final screens = <ScanArchive>{}; // one for each visit
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scan-list');
      archive = ScanArchive(
        LocalVaultStorage(Directory('${root.path}/vault')),
        clock: () => clock,
      );
      forms = await archive.createCollection('Forms');
      final page = Uint8List.fromList([1, 2, 3]);
      for (final source in ['waiting.jpg', 'checked.jpg']) {
        clock = clock.subtract(const Duration(minutes: 1));
        final scan = await archive.addScan(
          forms,
          original: page,
          page: page,
          source: source,
        );
        if (source == 'waiting.jpg') continue;
        await archive.review(
          scan,
          fields: {
            'name': 'Ana Example',
            'course': 'Games',
            'lines': [
              {'text': 'Arduino Uno', 'qty': 2},
            ],
          },
        );
      }
    });
    Future<void> open() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          home: DigitisationScreen(
            storage: archive.storage,
            host: ScanListHost(prefs: () => kept, onPrefsChanged: kept.addAll),
          ),
        ),
      );
      await settleUntil(tester, () => find.text('Forms').evaluate().isNotEmpty);
      await tester.tap(find.text('Forms'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      // The shelf already read the records. No more file I/O before paint.
      expect(find.text('Ana Example'), findsWidgets);
      await settleUntil(
        tester,
        () => find.text('Ana Example').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      screens.add(
        tester.widget<CollectionScreen>(find.byType(CollectionScreen)).archive,
      );
    }

    await open();
    expect(find.text('waiting.jpg'), findsOneWidget);
    await toggleTick(tester, 'status', 'Reviewed');
    expect(find.text('waiting.jpg'), findsNothing);
    expect(find.text('Ana Example'), findsOneWidget);
    await clearTicks(tester, 'status');

    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'arduino');
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('waiting.jpg'), findsNothing);
    expect(find.text('Ana Example'), findsOneWidget);
    await tester.tap(find.byTooltip('Close search'));
    await tester.pumpAndSettle();
    expect(find.text('waiting.jpg'), findsOneWidget);

    // The table opens inside the collection, and the next visit starts there.
    await tester.tap(find.byKey(const Key('list-layout')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Table'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Forms'), findsOneWidget);
    expect(find.byKey(const Key('list-cards')), findsNothing);
    await open();
    expect(find.byKey(const Key('list-cards')), findsNothing);
    expect(find.text('Ana Example'), findsWidgets);

    await tester.pumpWidget(const SizedBox());
    for (final screen in screens) {
      await _summariesSaved(tester, screen);
    }
    await tester.runAsync(() => deleteTempDir(root));
  });

  testWidgets('a deleted page goes and comes back before its files do', (
    tester,
  ) async {
    late Directory root;
    late _SlowStorage storage;
    late ScanArchive archive;
    late ScanCollection forms;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scan-delete');
      storage = _SlowStorage(Directory('${root.path}/vault'));
      var clock = DateTime(2026, 12, 15, 10);
      archive = ScanArchive(storage, clock: () => clock);
      forms = await archive.createCollection('Forms');
      final page = Uint8List.fromList([1, 2, 3]);
      for (final source in ['a.jpg', 'b.jpg', 'c.jpg']) {
        clock = clock.subtract(const Duration(minutes: 1));
        await archive.addScan(
          forms,
          original: page,
          page: page,
          source: source,
        );
      }
    });
    Future<int> stored() async =>
        (await tester.runAsync(() => archive.scans(forms.id)))!.length;
    Future<void> delete() async {
      await tester.longPress(find.text('b.jpg'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete page'));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: CollectionScreen(archive: archive, collection: forms),
      ),
    );
    await settleUntil(tester, () => find.text('b.jpg').evaluate().isNotEmpty);
    await tester.pumpAndSettle();

    // The files wait, the list and the Undo offer do not.
    storage.gate = Completer<void>();
    await delete();
    expect(find.text('b.jpg'), findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('b.jpg')).dy,
      inExclusiveRange(
        tester.getTopLeft(find.text('a.jpg')).dy,
        tester.getTopLeft(find.text('c.jpg')).dy,
      ),
    );
    storage.gate!.complete();
    final notes = Directory('${root.path}/vault/$scanNotesDir/${forms.id}');
    await settleUntil(
      tester,
      () => storage.deleted >= 4 && notes.listSync().length == 3,
    );
    await tester.pumpAndSettle();
    expect(await stored(), 3);
    expect(find.text('b.jpg'), findsOneWidget);

    // A delete that fails brings the row back and says so.
    storage.gate = Completer<void>();
    await delete();
    expect(find.text('b.jpg'), findsNothing);
    storage.refuse = true;
    storage.gate!.complete();
    await settleUntil(tester, () => find.text('b.jpg').evaluate().isNotEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Could not delete the page'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await _summariesSaved(tester, archive);
    await tester.runAsync(() => deleteTempDir(root));
  });

  testWidgets('Prev, Next, Alt+arrows; the split switches and drags', (
    tester,
  ) async {
    late Directory root;
    late ScanArchive archive;
    late ScanCollection forms;
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(
      () => PictureSplitLayout.set(const PictureSplitLayout(), save: false),
    );
    final page = encodeJpeg(RgbaImage(Uint8List(32 * 32 * 4), 32, 32));
    var clock = DateTime(2026, 12, 15, 10);
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scan-browse');
      archive = ScanArchive(
        LocalVaultStorage(Directory('${root.path}/vault')),
        clock: () => clock,
      );
      forms = await archive.createCollection('Forms');
      for (final source in ['a.jpg', 'b.jpg', 'c.jpg']) {
        clock = clock.subtract(const Duration(minutes: 1));
        await archive.addScan(
          forms,
          original: page,
          page: page,
          source: source,
        );
      }
    });
    Future<void> settle(bool Function() done) async {
      await settleUntil(tester, done);
      await tester.pump(const Duration(seconds: 1));
    }

    Finder title(String text) => find.widgetWithText(AppBar, text);
    await tester.pumpWidget(
      MaterialApp(
        home: CollectionScreen(archive: archive, collection: forms),
      ),
    );
    await settle(() => find.text('b.jpg').evaluate().isNotEmpty);
    await tester.tap(find.text('b.jpg'));
    await settle(() => title('b.jpg').evaluate().isNotEmpty);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await settle(() => title('c.jpg').evaluate().isNotEmpty);
    expect(title('c.jpg'), findsOneWidget);
    final next = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.chevron_right),
    );
    expect(next.onPressed, isNull, reason: 'last scan');

    await tester.tap(find.byTooltip('Previous scan'));
    await settle(() => title('b.jpg').evaluate().isNotEmpty);
    await tester.tap(find.byTooltip('Previous scan'));
    await settle(() => title('a.jpg').evaluate().isNotEmpty);
    expect(title('a.jpg'), findsOneWidget);

    await settle(
      () => find.byTooltip('Page above the text').evaluate().isNotEmpty,
    );
    await tester.tap(find.byTooltip('Page above the text'));
    await tester.pump();
    expect(PictureSplitLayout.current.value.stacked, isTrue);
    expect(find.byTooltip('Page beside the text'), findsOneWidget);
    final before = PictureSplitLayout.current.value.share;
    await tester.drag(
      find.byKey(const ValueKey('picture-split-divider')),
      const Offset(0, 100),
    );
    await tester.pump();
    expect(PictureSplitLayout.current.value.share, greaterThan(before));

    // A pinned view keeps its zoom on the next scan.
    Future<void> alt(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();
    }

    double scale() => tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!
        .value
        .getMaxScaleOnAxis();
    await alt(LogicalKeyboardKey.keyP);
    await alt(LogicalKeyboardKey.keyW);
    await tester.pump();
    final zoomed = scale();
    expect(zoomed, greaterThan(1));
    await alt(LogicalKeyboardKey.arrowRight);
    await settle(
      () =>
          title('b.jpg').evaluate().isNotEmpty &&
          find.byType(InteractiveViewer).evaluate().isNotEmpty &&
          (scale() - zoomed).abs() < 1e-6,
    );
    expect(title('b.jpg'), findsOneWidget);
    expect(scale(), closeTo(zoomed, 1e-6));

    await tester.pumpWidget(const SizedBox());
    await _summariesSaved(tester, archive);
    await tester.runAsync(() => deleteTempDir(root));
  });

  testWidgets('a page that cannot be stored is kept until it can', (
    tester,
  ) async {
    late Directory root;
    late _FullStorage storage;
    late ScanArchive archive;
    late ScanCollection forms;
    final photo = encodeJpeg(
      RgbaImage(Uint8List.fromList(List.filled(64 * 64 * 4, 200)), 64, 64),
    );
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scan-full');
      storage = _FullStorage(root)..broken = false;
      archive = ScanArchive(storage);
      forms = await archive.createCollection('Forms');
      storage.broken = true;
    });
    Future<int> stored() async =>
        (await tester.runAsync(() => archive.scans(forms.id)))!.length;
    Widget screen() => MaterialApp(
      home: CollectionScreen(
        key: UniqueKey(),
        archive: archive,
        collection: forms,
        pickPhotos: () async => [photo],
      ),
    );
    await tester.pumpWidget(screen());
    await settleUntil(
      tester,
      () => find.text('No scans yet').evaluate().isNotEmpty,
    );
    await tester.tap(find.byTooltip('Import photos'));
    await tester.pump();
    final save = find.byWidgetPredicate(
      (w) => w is FilledButton && w.onPressed != null,
    );
    await settleUntil(tester, () => save.evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(save);
    final again = find.text('Try again');
    await settleUntil(
      tester,
      () => again.evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 50),
    );
    expect(
      find.text('Could not save 1 page. It is kept on this device.'),
      findsOneWidget,
    );

    // Leaving the collection, or a new start of the app, does not lose it.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(screen());
    await settleUntil(
      tester,
      () => again.evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 50),
    );
    expect(again, findsOneWidget);
    storage.broken = false;
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(again);
    await settleUntilAsync(
      tester,
      () async => (await archive.scans(forms.id)).isNotEmpty,
    );
    expect(await stored(), 1);
    // Nothing is left behind, so it is not stored twice.
    final kept = Directory('${root.path}/.anthorum/scan-unsaved/${forms.id}');
    await settleUntil(tester, () => kept.listSync().isEmpty);
    expect(kept.listSync(), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await _summariesSaved(tester, archive);
    await tester.runAsync(() => deleteTempDir(root));
  });

  testWidgets('a page with no file on this device is not called kept', (
    tester,
  ) async {
    late Directory root;
    late _FullStorage storage;
    late ScanArchive archive;
    late ScanCollection forms;
    final photo = encodeJpeg(
      RgbaImage(Uint8List.fromList(List.filled(64 * 64 * 4, 200)), 64, 64),
    );
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scan-nowhere');
      storage = _FullStorage(root)..broken = false;
      archive = ScanArchive(storage);
      forms = await archive.createCollection('Forms');
      storage.broken = true;
      // The folder for kept pages cannot be made.
      File('${root.path}/.anthorum/scan-unsaved')
        ..createSync(recursive: true)
        ..writeAsStringSync('');
    });
    await tester.pumpWidget(
      MaterialApp(
        home: CollectionScreen(
          archive: archive,
          collection: forms,
          pickPhotos: () async => [photo],
        ),
      ),
    );
    await settleUntil(
      tester,
      () => find.text('No scans yet').evaluate().isNotEmpty,
    );
    await tester.tap(find.byTooltip('Import photos'));
    await tester.pump();
    final save = find.byWidgetPredicate(
      (w) => w is FilledButton && w.onPressed != null,
    );
    await settleUntil(tester, () => save.evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(save);
    final again = find.text('Try again');
    await settleUntil(
      tester,
      () => again.evaluate().isNotEmpty,
      pump: const Duration(milliseconds: 50),
    );
    expect(find.textContaining('kept on this device'), findsNothing);
    expect(find.textContaining('Keep this screen open'), findsWidgets);

    storage.broken = false;
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(again);
    await settleUntilAsync(
      tester,
      () async => (await archive.scans(forms.id)).isNotEmpty,
    );
    await tester.pumpWidget(const SizedBox());
    await _summariesSaved(tester, archive);
    await tester.runAsync(() => deleteTempDir(root));
  });

  testWidgets('a taken page is on disk before it is flattened', (tester) async {
    late Directory root;
    late ScanArchive archive;
    late ScanCollection forms;
    final photo = encodeJpeg(
      RgbaImage(Uint8List.fromList(List.filled(64 * 64 * 4, 200)), 64, 64),
    );
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scan-raw');
      archive = ScanArchive(LocalVaultStorage(root));
      forms = await archive.createCollection('Forms');
    });
    Widget screen() => MaterialApp(
      home: CollectionScreen(
        key: UniqueKey(),
        archive: archive,
        collection: forms,
        cameraFactory: _Camera.new,
      ),
    );
    await tester.pumpWidget(screen());
    await settleUntil(
      tester,
      () => find.text('No scans yet').evaluate().isNotEmpty,
    );
    await tester.tap(find.byTooltip('Scan'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final camera = tester.widget<CaptureScreen>(find.byType(CaptureScreen));
    // The app stops here: the flat page never comes.
    unawaited(
      camera.onSave(
        PendingScan(
          () => Completer<ScanResult>().future,
          photo: photo,
          quad: Quad.frame(64, 64),
        ),
      ),
    );
    final kept = Directory('${root.path}/.anthorum/scan-unsaved/${forms.id}');
    bool onDisk() =>
        kept.existsSync() &&
        kept.listSync().any((f) => f.path.endsWith('.photo.jpg'));
    await settleUntil(tester, onDisk);
    expect(onDisk(), isTrue);

    await tester.pumpWidget(const SizedBox());
    ScanKeep.newRun();
    await tester.pumpWidget(screen());
    await settleUntilAsync(
      tester,
      () async => (await archive.scans(forms.id)).isNotEmpty,
    );
    await settleUntil(tester, () => kept.listSync().isEmpty);
    expect(kept.listSync(), isEmpty);
    expect(await tester.runAsync(() => archive.scans(forms.id)), hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await _summariesSaved(tester, archive);
    await tester.runAsync(() => deleteTempDir(root));
  });

  testWidgets('a kept page that is already stored is stored once', (
    tester,
  ) async {
    late Directory root;
    late ScanArchive archive;
    late ScanCollection forms;
    final photo = encodeJpeg(
      RgbaImage(Uint8List.fromList(List.filled(64 * 64 * 4, 200)), 64, 64),
    );
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scan-once');
      archive = ScanArchive(LocalVaultStorage(root));
      forms = await archive.createCollection('Forms');
      final keep = ScanKeep(archive.storage);
      final kept = await keep.page(forms.id, photo, Quad.frame(64, 64));
      // Stored, and the app stopped before the kept files went.
      await archive.addScan(forms, original: photo, page: photo, id: kept.id);
    });
    ScanKeep.newRun();
    await tester.pumpWidget(
      MaterialApp(
        home: CollectionScreen(archive: archive, collection: forms),
      ),
    );
    final kept = Directory('${root.path}/.anthorum/scan-unsaved/${forms.id}');
    await settleUntil(tester, () => kept.listSync().isEmpty);
    expect(kept.listSync(), isEmpty);
    expect(await tester.runAsync(() => archive.scans(forms.id)), hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await _summariesSaved(tester, archive);
    await tester.runAsync(() => deleteTempDir(root));
  });

  testWidgets('typed corrections are back after Next and after leaving', (
    tester,
  ) async {
    late Directory root;
    late ScanArchive archive;
    late ScanCollection forms;
    late List<ScanRecord> scans;
    final page = encodeJpeg(RgbaImage(Uint8List(16 * 16 * 4), 16, 16));
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scan-draft');
      archive = ScanArchive(LocalVaultStorage(root));
      forms = await archive.createCollection('Forms');
      for (var i = 0; i < 2; i++) {
        await archive.addScan(forms, original: page, page: page);
      }
      scans = await archive.scans(forms.id);
    });
    Future<void> open() async {
      await tester.pumpWidget(
        MaterialApp(
          home: ScanReviewScreen(
            key: UniqueKey(),
            archive: archive,
            collection: forms,
            record: scans.first,
            scans: scans,
          ),
        ),
      );
    }

    final name = find.widgetWithText(TextField, 'Name');
    Future<void> shown(String text) async {
      await settleUntil(
        tester,
        () =>
            name.evaluate().isNotEmpty &&
            tester.widget<TextField>(name).controller!.text == text,
      );
      expect(tester.widget<TextField>(name).controller!.text, text);
    }

    await open();
    await shown('');
    await tester.enterText(name, 'Ana Example');
    // A desktop app that quits now keeps what was typed.
    final kept = File(
      '${root.path}/.anthorum/scan-unsaved/${forms.id}/'
      '${scans.first.id}.draft.json',
    );
    unawaited(saveBeforeExit());
    await settleUntil(tester, kept.existsSync);
    expect(kept.existsSync(), isTrue);
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pump();
    await shown('');
    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pump();
    await shown('Ana Example');
    expect(find.textContaining('not marked reviewed yet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await open();
    await shown('Ana Example');

    // Marked reviewed: the draft has done its work.
    await tester.tap(find.text('Mark reviewed'));
    await settleUntilAsync(
      tester,
      () async =>
          (await archive.scan(forms.id, scans.first.id))?.fields['name'] ==
          'Ana Example',
    );
    await tester.pumpWidget(const SizedBox());
    final draft = File(
      '${root.path}/.anthorum/scan-unsaved/${forms.id}/'
      '${scans.first.id}.draft.json',
    );
    await settleUntil(tester, () => !draft.existsSync());
    expect(draft.existsSync(), isFalse);
    await _summariesSaved(tester, archive);
    await tester.runAsync(() => deleteTempDir(root));
  });

  testWidgets('scans that cannot be read show Retry, not a spinner', (
    tester,
  ) async {
    late Directory root;
    late _FullStorage storage;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scan-unread');
      storage = _FullStorage(root)..broken = false;
      await ScanArchive(storage).createCollection('Forms');
    });
    storage.unreadable = true;
    await tester.pumpWidget(
      MaterialApp(home: DigitisationScreen(storage: storage)),
    );
    await settleUntil(tester, () => find.text('Retry').evaluate().isNotEmpty);
    storage.unreadable = false;
    await tester.tap(find.text('Retry'));
    await settleUntil(tester, () => find.text('Forms').evaluate().isNotEmpty);
    expect(find.text('Forms'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => deleteTempDir(root));
  });
}

class _Camera implements ScanCamera {
  @override
  Stream<GrayFrame> get frames => const Stream.empty();
  @override
  Future<void> start() async {}
  @override
  Widget preview() => const SizedBox.shrink();
  @override
  Future<Uint8List> takePicture() async => Uint8List(0);
  @override
  Future<void> resume() async {}
  @override
  Future<bool> setTorch(bool on) async => true;
  @override
  Future<List<double>> zoomSteps() async => const [1];
  @override
  Future<void> setZoom(double level) async {}
  @override
  Future<void> dispose() async {}
}

/// Deleting waits for [gate].
/// The disk says no to the scans while [broken].
class _FullStorage extends LocalVaultStorage {
  _FullStorage(super.root);
  bool broken = true;
  bool unreadable = false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) =>
      broken && path.startsWith('assets/scans/')
      ? throw const FileSystemException('disk full')
      : super.writeBytes(path, bytes);
  @override
  Future<List<VaultStorageEntry>> listNow({
    String path = '',
    bool recursive = false,
  }) => unreadable && path.startsWith('assets/scans')
      ? throw const FileSystemException('not reachable')
      : super.listNow(path: path, recursive: recursive);
}

class _SlowStorage extends LocalVaultStorage {
  _SlowStorage(super.root);

  Completer<void>? gate;
  int deleted = 0;
  bool refuse = false;

  @override
  Future<void> delete(String path) async {
    await gate?.future;
    if (refuse) throw const FileSystemException('no access');
    await super.delete(path);
    if (gate != null) deleted++;
  }
}
