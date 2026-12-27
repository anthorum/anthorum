import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_digitisation/src/scan_camera.dart';
import 'package:anthorum_digitisation/src/scan_capture.dart';
import 'package:anthorum_scan/anthorum_scan.dart' show RgbaImage, encodeJpeg;

import '../support/settle.dart';
import '../support/temp_dir.dart';

/// A photo the phone does not give out yet.
class _StuckPhoto extends Fake implements File {
  _StuckPhoto(this.path);
  @override
  final String path;
  bool stuck = true;

  @override
  Future<Uint8List> readAsBytes() async =>
      throw FileSystemException('busy', path);
  @override
  Future<bool> exists() => File(path).exists();
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      stuck ? throw FileSystemException('busy', path) : File(path).delete();
}

void main() {
  test(
    'a screen closed while the phone looks for cameras opens none',
    () async {
      final asked = Completer<List<CameraDescription>>();
      final camera = PluginScanCamera(cameras: () => asked.future);
      final start = camera.start();
      await camera.dispose();
      asked.complete(const [
        CameraDescription(
          name: 'back',
          lensDirection: CameraLensDirection.back,
          sensorOrientation: 90,
        ),
      ]);
      // Without a camera plugin, opening one would throw here.
      await start;
      expect(await camera.zoomSteps(), isEmpty);
    },
  );

  test('the photo file does not stay behind', () async {
    final folder = await Directory.systemTemp.createTemp('scan-photo');
    addTearDown(() => deleteTempDir(folder));
    final file = File('${folder.path}/photo.jpg');
    await file.writeAsBytes([1, 2, 3]);
    expect(await takeFile(file), [1, 2, 3]);
    expect(await file.exists(), isFalse);
  });

  test('a photo that can not be read or deleted goes with the next', () async {
    final folder = await Directory.systemTemp.createTemp('scan-photo');
    addTearDown(() => deleteTempDir(folder));
    final stuck = _StuckPhoto('${folder.path}/stuck.jpg');
    await File(stuck.path).writeAsBytes([1]);
    await expectLater(takeFile(stuck), throwsA(isA<FileSystemException>()));
    expect(await stuck.exists(), isTrue);
    stuck.stuck = false;
    final next = File('${folder.path}/next.jpg');
    await next.writeAsBytes([2]);
    expect(await takeFile(next), [2]);
    expect(folder.listSync(), isEmpty);
  });

  testWidgets('a page corner moves with the keys and with a screen reader', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final photo = encodeJpeg(
      RgbaImage(
        Uint8List(200 * 300 * 4)..fillRange(0, 200 * 300 * 4, 120),
        200,
        300,
      ),
    );
    await tester.pumpWidget(MaterialApp(home: PageCheckScreen(photo: photo)));
    final corner = find.bySemanticsLabel('Top left corner of the page');
    await settleUntil(tester, () => corner.evaluate().isNotEmpty);

    final before = tester.getCenter(corner);
    tester.semantics.customAction(
      find.semantics.byLabel('Top left corner of the page'),
      const CustomSemanticsAction(label: 'Move right'),
    );
    await tester.pump();
    final moved = tester.getCenter(corner);
    expect(moved.dx, greaterThan(before.dx));
    expect(moved.dy, before.dy);

    Focus.of(
      tester.element(
        find.descendant(of: corner, matching: find.byType(DecoratedBox)),
      ),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(tester.getCenter(corner).dy, greaterThan(moved.dy));
    semantics.dispose();
  });
}
