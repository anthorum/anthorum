// Renders the sample diagrams with the real Whiteboard to PNGs in
// $AUDIT_OUT (manual audit screenshots). Skipped without AUDIT_OUT.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';
import '../../packages/anthorum_core/test/support/diagram_samples.dart';

final _out = Platform.environment['AUDIT_OUT'];

Future<void> _font() async {
  final bytes = File('docs/fonts/InterVariable.ttf').readAsBytesSync();
  for (final family in ['Roboto', 'Inter', '.SF UI Text', 'MaterialIcons']) {
    final loader = FontLoader(family)
      ..addFont(Future.value(ByteData.view(bytes.buffer)));
    await loader.load();
  }
}

void main() {
  setUpAll(() async {
    if (_out != null) await _font();
  });
  for (final MapEntry(key: name, value: source) in {
    ...allMermaidSamples,
    ...journeySamples,
    ...umlSamples,
    ...axisSamples,
  }.entries) {
    testWidgets('render $name', skip: _out == null, (tester) async {
      tester.view.physicalSize = const Size(1080, 1500);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('audit'),
      ))!;
      addTearDown(() => deleteTempDir(dir));
      final board = mermaidTextBoard(source, id: name, title: name);
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: anthorumTheme(Brightness.light),
            home: Whiteboard(
              board: board,
              storage: LocalVaultStorage(dir),
              index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$_out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    });
  }
}
