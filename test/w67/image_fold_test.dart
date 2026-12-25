import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/fold_store.dart';

import '../support/temp_dir.dart';

/// A 200x100 picture: aspect 2:1, taller than the 64 px fold height.
Future<Uint8List> _widePng() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    const Rect.fromLTWH(0, 0, 200, 100),
    Paint()..color = const Color(0xFF336699),
  );
  final image = await recorder.endRecording().toImage(200, 100);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  return bytes!.buffer.asUint8List();
}

void main() {
  tearDown(() => FoldStore.instance = null);

  testWidgets(
    'folded = whole 64 px thumbnail at the picture position (W67.C-9)',
    (tester) async {
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('w67-fold-'),
      ))!;
      addTearDown(() => deleteTempDir(dir));
      FoldStore.instance = (await tester.runAsync(
        () => FoldStore.open(File('${dir.path}/fold_state.json')),
      ))!;
      final png = (await tester.runAsync(_widePng))!;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnthorumReadView(
              source: '#image("/assets/x.png")\n\nПробежка',
              imageResolver: (_) async => png,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => precacheImage(
          tester.widget<Image>(find.byType(Image)).image,
          tester.element(find.byType(Image)),
        ),
      );
      await tester.pumpAndSettle();

      final picture = tester.getRect(find.byType(Image));
      final aspect = picture.width / picture.height;
      final gapOpen =
          picture.right - tester.getRect(find.byType(IconButton)).right;

      await tester.tap(find.byTooltip('Collapse image'));
      await tester.pumpAndSettle();

      final strip = tester.getRect(find.byKey(const ValueKey('image-folded')));
      expect(strip.height, kImageFoldHeight);
      expect(strip.width, closeTo(kImageFoldHeight * aspect, 2));
      expect(strip.left, closeTo(picture.left, 1));
      final gapFolded =
          strip.right - tester.getRect(find.byType(IconButton)).right;
      expect(gapFolded, closeTo(gapOpen, 1));
    },
  );
}
