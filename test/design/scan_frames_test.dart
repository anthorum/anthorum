import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_digitisation/src/scan_camera.dart';
import 'package:anthorum_digitisation/src/scan_capture.dart';
import 'package:anthorum_digitisation/src/scan_review.dart';
import 'package:anthorum_digitisation/src/scan_screens.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/widgets/picture_split.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_scan/anthorum_scan.dart';

import '../support/temp_dir.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

/// The Digitisation extension's screens against their FigCraft frames
/// (DS.4). Made-up names only.
Map<String, Object?> _spec(String frame, Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/${frame}_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

/// A small JPEG: a white sheet on a dark table.
Uint8List _photo() {
  const w = 120, h = 90;
  final bytes = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final inside = x > 25 && x < 95 && y > 10 && y < 80;
      final v = inside ? 235 : 40;
      bytes.setAll((y * w + x) * 4, [v, v, v, 255]);
    }
  }
  return encodeJpeg(RgbaImage(bytes, w, h));
}

class _FakeCamera implements ScanCamera {
  final _frames = StreamController<GrayFrame>.broadcast();
  @override
  Stream<GrayFrame> get frames => _frames.stream;
  @override
  Future<void> start() async {}
  @override
  Widget preview() => const AspectRatio(
    aspectRatio: 3 / 4,
    child: ColoredBox(color: Colors.black54),
  );
  @override
  Future<Uint8List> takePicture() async => _photo();
  @override
  Future<void> resume() async {}
  @override
  Future<bool> setTorch(bool on) async => true;
  @override
  Future<List<double>> zoomSteps() async => const [1, 2, 3];
  @override
  Future<void> setZoom(double level) async {}
  @override
  Future<void> dispose() => _frames.close();
}

/// An Archive vault with two collections and three scans.
Future<(ScanArchive, ScanCollection, ScanRecord)> _vault(Directory root) async {
  var clock = DateTime(2026, 12, 14, 19, 5);
  final archive = ScanArchive(
    LocalVaultStorage(Directory('${root.path}/vault')),
    clock: () => clock,
  );
  final forms = await archive.createCollection('IADE loan forms');
  await archive.createCollection('Lab notes', type: 'paper');
  final page = _photo();
  clock = DateTime(2026, 12, 14, 18, 0);
  final reviewed = await archive.addScan(forms, original: page, page: page);
  await archive.review(
    reviewed,
    fields: {'name': 'Ana Example', 'out_on': '2026-03-10'},
    read: {'name': 'Ana Exmple', 'out_on': '2026-03-10'},
  );
  clock = DateTime(2026, 12, 14, 18, 30);
  final read = await archive.addScan(
    forms,
    original: page,
    page: page,
    source: 'batch01/GOPR1912.JPG',
  );
  await archive.storage.writeText(
    scanReadingPath(forms.id, read.id),
    jsonEncode({
      'model': 'tylog-form-ocr iade-techlab studio-page',
      'kind': 'form',
      'fields': {
        'name': 'Ana Example',
        'out_on': '2026-03-10',
        'back_on': '2026-03-11',
        'lines': [
          {'text': 'Arduino Uno', 'qty': 2},
        ],
      },
      'confidence': {'name': 0.55},
    }),
  );
  clock = DateTime(2026, 12, 14, 19, 5);
  await archive.addScan(forms, original: page, page: page);
  return (archive, forms, (await archive.scan(forms.id, read.id))!);
}

Future<void> _settle(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
}

void _expectFrame(WidgetTester tester, String frame, Brightness brightness) {
  final result = compareScreen(
    tester,
    frameDigest(_spec(frame, brightness)),
    brightness: brightness,
    unordered: const {'Cancel'},
  );
  expect(result.ok, isTrue, reason: result.toString());
}

void main() {
  late Directory root;
  late ScanArchive archive;
  late ScanCollection forms;
  late ScanRecord read;

  Future<void> pump(
    WidgetTester tester,
    Brightness brightness,
    Widget home,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('scan-frame');
      (archive, forms, read) = await _vault(root);
    });
    await tester.pumpWidget(
      MaterialApp(theme: anthorumTheme(brightness), home: home),
    );
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => deleteTempDir(root));
  }

  for (final brightness in Brightness.values) {
    testWidgets('scan_collections ${brightness.name} frame', (tester) async {
      await pump(tester, brightness, const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: DigitisationScreen(storage: archive.storage),
        ),
      );
      await _settle(tester, () => find.text('Lab notes').evaluate().isNotEmpty);
      _expectFrame(tester, 'scan_collections', brightness);
      await finish(tester);
    });

    testWidgets('scan_new_collection ${brightness.name} frame', (tester) async {
      await pump(tester, brightness, const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: DigitisationScreen(storage: archive.storage),
        ),
      );
      await _settle(tester, () => find.text('Lab notes').evaluate().isNotEmpty);
      await tester.tap(find.byTooltip('New collection'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'IADE loan forms');
      await tester.pump();
      _expectFrame(tester, 'scan_new_collection', brightness);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await finish(tester);
    });

    testWidgets('scan_collection ${brightness.name} frame', (tester) async {
      await pump(tester, brightness, const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: CollectionScreen(
            archive: archive,
            collection: forms,
            pickPhotos: () async => const [],
            cameraFactory: _FakeCamera.new,
          ),
        ),
      );
      await _settle(
        tester,
        () => find.text('Waiting for the reader').evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(seconds: 1)); // the FAB scales in
      _expectFrame(tester, 'scan_collection', brightness);
      await finish(tester);
    });

    testWidgets('scan_collection_table ${brightness.name} frame', (
      tester,
    ) async {
      await pump(tester, brightness, const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: CollectionScreen(
            archive: archive,
            collection: forms,
            pickPhotos: () async => const [],
            cameraFactory: _FakeCamera.new,
          ),
        ),
      );
      await _settle(
        tester,
        () => find.text('Waiting for the reader').evaluate().isNotEmpty,
      );
      await tester.tap(find.byKey(const Key('list-layout')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Table'));
      await tester.pumpAndSettle();
      _expectFrame(tester, 'scan_collection_table', brightness);
      await finish(tester);
    });

    testWidgets('scan_collection_menu and _removed ${brightness.name} frames', (
      tester,
    ) async {
      await pump(tester, brightness, const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: CollectionScreen(
            archive: archive,
            collection: forms,
            pickPhotos: () async => const [],
            cameraFactory: _FakeCamera.new,
          ),
        ),
      );
      await _settle(
        tester,
        () => find.text('Waiting for the reader').evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(seconds: 1));
      final row = find.ancestor(
        of: find.text('batch01/GOPR1912.JPG'),
        matching: find.byType(ListTile),
      );
      await tester.tap(
        find.descendant(of: row, matching: find.byTooltip('More')),
      );
      await tester.pumpAndSettle();
      _expectFrame(tester, 'scan_collection_menu', brightness);
      await tester.tap(find.text('Delete page'));
      await tester.pump();
      await _settle(
        tester,
        () => find.text('batch01/GOPR1912.JPG').evaluate().isEmpty,
      );
      await tester.pump(const Duration(seconds: 1));
      _expectFrame(tester, 'scan_collection_removed', brightness);
      // The list does not wait for the files.
      final folder = Directory(
        '${root.path}/vault/${scanFolder(forms.id, read.id)}',
      );
      final note = File(
        '${root.path}/vault/${scanNotePath(forms.id, read.id)}',
      );
      await _settle(tester, () => !folder.existsSync());
      expect(
        await tester.runAsync(() => archive.scans(forms.id)),
        hasLength(2),
      );
      await tester.tap(find.text('Undo'));
      await _settle(
        tester,
        () => find.text('batch01/GOPR1912.JPG').evaluate().isNotEmpty,
      );
      await _settle(tester, note.existsSync); // written last
      expect(
        await tester.runAsync(() => archive.scans(forms.id)),
        hasLength(3),
      );
      await tester.pump(const Duration(seconds: 5));
      await finish(tester);
    });

    testWidgets('scan_capture ${brightness.name} frame', (tester) async {
      await pump(tester, brightness, const SizedBox());
      final saved = <PendingScan>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: CaptureScreen(
            camera: _FakeCamera(),
            onSave: (r) async => saved.add(r),
            initialSaved: 2,
          ),
        ),
      );
      await tester.pump();
      _expectFrame(tester, 'scan_capture', brightness);
      await finish(tester);
    });

    testWidgets('scan_page_check ${brightness.name} frame', (tester) async {
      await pump(tester, brightness, const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: PageCheckScreen(photo: _photo()),
        ),
      );
      await _settle(
        tester,
        () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
      );
      expect(find.text('Check page'), findsOneWidget, reason: 'page found');
      _expectFrame(tester, 'scan_page_check', brightness);
      await finish(tester);
    });

    testWidgets('scan_review ${brightness.name} frame', (tester) async {
      await pump(tester, brightness, const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: ScanReviewScreen(
            archive: archive,
            collection: forms,
            record: read,
          ),
        ),
      );
      await _settle(
        tester,
        () => find.text('2026-03-11').evaluate().isNotEmpty,
      );
      _expectFrame(tester, 'scan_review', brightness);
      await finish(tester);
    });

    testWidgets('scan_review_desktop ${brightness.name} frame', (tester) async {
      await pump(tester, brightness, const SizedBox());
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: ScanReviewScreen(
            archive: archive,
            collection: forms,
            record: read,
          ),
        ),
      );
      await _settle(
        tester,
        () => find.text('2026-03-11').evaluate().isNotEmpty,
      );
      expect(find.byType(PictureSplit), findsOneWidget, reason: 'side by side');
      await tester.enterText(
        find.widgetWithText(TextField, 'Ana Example'),
        'Ana Exemplo',
      );
      await tester.pump();
      _expectFrame(tester, 'scan_review_desktop', brightness);
      await finish(tester);
    });

    testWidgets('scan_review_desktop_stacked ${brightness.name} frame', (
      tester,
    ) async {
      await pump(tester, brightness, const SizedBox());
      tester.view.physicalSize = const Size(1280, 1400);
      PictureSplitLayout.set(
        const PictureSplitLayout(stacked: true),
        save: false,
      );
      addTearDown(
        () => PictureSplitLayout.set(const PictureSplitLayout(), save: false),
      );
      final scans = (await tester.runAsync(() => archive.scans(forms.id)))!;
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: ScanReviewScreen(
            archive: archive,
            collection: forms,
            record: read,
            scans: scans,
          ),
        ),
      );
      await _settle(
        tester,
        () => find.text('2026-03-11').evaluate().isNotEmpty,
      );
      expect(find.byTooltip('Previous scan'), findsOneWidget);
      expect(find.byTooltip('Page beside the text'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Ana Example'),
        'Ana Exemplo',
      );
      await tester.pump();
      _expectFrame(tester, 'scan_review_desktop_stacked', brightness);
      await finish(tester);
    });
  }
}
