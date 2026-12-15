import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tylog/scan/scan_screens.dart';
import 'package:tylog_core/tylog_core.dart';
import 'package:tylog_scan/tylog_scan.dart' show RgbaImage, encodeJpeg;

import 'support/temp_dir.dart';

void main() {
  test('item lines round trip', () {
    final lines = linesFromText(
      '2 × Arduino Uno\n3x jumpers\n\nUSB cable\n0 broken',
    );
    expect(lines, [
      {'text': 'Arduino Uno', 'qty': 2},
      {'text': 'jumpers', 'qty': 3},
      {'text': 'USB cable', 'qty': 1},
      {'text': '0 broken', 'qty': 1},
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
    for (
      var i = 0;
      i < 100 && find.text('Ana Exampel').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.text('2 × Arduino'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Ana Exampel'),
      'Ana Example',
    );
    await tester.tap(find.byTooltip('Mark reviewed'));
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    final saved = await tester.runAsync(() => archive.scan(forms.id, scan.id));
    expect(saved!.status, ScanStatus.reviewed);
    expect(saved.fields['name'], 'Ana Example');
    expect(saved.fields['lines'], [
      {'text': 'Arduino', 'qty': 2},
    ]);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => deleteTempDir(root));
  });

  // The image jobs run in another isolate, which threw "object is unsendable"
  // when their closure carried the State: the view then loaded for ever.
  testWidgets('the page check finds the page and shows black and white', (
    tester,
  ) async {
    final page = encodeJpeg(
      RgbaImage(
        Uint8List.fromList(List.filled(64 * 64 * 4, 200)),
        64,
        64,
      ),
    );
    Future<void> waitFor(Finder finder) async {
      for (var i = 0; i < 250 && finder.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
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
}
