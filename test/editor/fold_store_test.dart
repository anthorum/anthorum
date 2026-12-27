import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/fold_store.dart';
import '../support/temp_dir.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

/// A 100x400 picture, tall enough that collapsing it is measurable.
Future<Uint8List> _tallPng() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    const Rect.fromLTWH(0, 0, 100, 400),
    Paint()..color = const Color(0xFF336699),
  );
  final image = await recorder.endRecording().toImage(100, 400);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  return bytes!.buffer.asUint8List();
}

void main() {
  tearDown(() => FoldStore.instance = null);

  test('a file that can’t be read is not written over', () async {
    final dir = await Directory.systemTemp.createTemp('fold-');
    addTearDown(() => deleteTempDir(dir));
    // Something there that reading refuses, also for root.
    final blocked = Directory('${dir.path}/fold_state.json')..createSync();
    final store = await FoldStore.open(File(blocked.path));
    await store.toggle('asset:/assets/a.png');
    expect(store.isFolded('asset:/assets/a.png'), isTrue);
    expect(blocked.existsSync(), isTrue);
  });

  test(
    'what was folded before is not lost when it can be read later',
    () async {
      final dir = await Directory.systemTemp.createTemp('fold-');
      addTearDown(() => deleteTempDir(dir));
      final file = File('${dir.path}/fold_state.json');
      final blocked = Directory(file.path)..createSync();
      final store = await FoldStore.open(file);
      blocked.deleteSync();
      file.writeAsStringSync('["asset:/assets/a.png"]');
      // Two at once: neither writes over what was there.
      await Future.wait([
        store.toggle('asset:/assets/b.png'),
        store.toggle('asset:/assets/c.png'),
      ]);
      expect(store.isFolded('asset:/assets/a.png'), isTrue);
      for (final name in ['a.png', 'b.png', 'c.png']) {
        expect(file.readAsStringSync(), contains(name));
      }
    },
  );

  test('fold state persists across reopen and stays out of notes', () async {
    final dir = await Directory.systemTemp.createTemp('fold-');
    addTearDown(() => deleteTempDir(dir));
    final file = File('${dir.path}/fold_state.json');
    final store = await FoldStore.open(file);
    expect(store.isFolded('asset:/assets/a.png'), isFalse);
    await store.toggle('asset:/assets/a.png');
    expect(
      (await FoldStore.open(file)).isFolded('asset:/assets/a.png'),
      isTrue,
    );
    await store.toggle('asset:/assets/a.png');
    expect(
      (await FoldStore.open(file)).isFolded('asset:/assets/a.png'),
      isFalse,
    );

    // Rapid toggles without awaiting: disk ends equal to memory.
    unawaited(store.toggle('asset:/assets/b.png'));
    unawaited(store.toggle('asset:/assets/b.png'));
    await store.toggle('asset:/assets/b.png');
    expect(store.isFolded('asset:/assets/b.png'), isTrue);
    expect(
      (await FoldStore.open(file)).isFolded('asset:/assets/b.png'),
      isTrue,
    );
  });

  testWidgets('pictures built before the store loads pick it up', (
    tester,
  ) async {
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('fold-late-'),
    ))!;
    addTearDown(() => deleteTempDir(dir));
    final tall = (await tester.runAsync(_tallPng))!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source: '#image("/assets/x.png", width: 100%)',
            imageResolver: (_) async => tall,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Collapse image'), findsNothing);
    FoldStore.instance = (await tester.runAsync(
      () => FoldStore.open(File('${dir.path}/fold_state.json')),
    ))!;
    await tester.pumpAndSettle();
    expect(find.byTooltip('Collapse image'), findsOneWidget);
  });

  testWidgets(
    'editor: an image collapses to a strip and back; source unchanged',
    (tester) async {
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('fold-ui-'),
      ))!;
      addTearDown(() => deleteTempDir(dir));
      FoldStore.instance = (await tester.runAsync(
        () => FoldStore.open(File('${dir.path}/fold_state.json')),
      ))!;
      const source = 'Run\n\n#image("/assets/x.png", width: 100%)\n\nПробежка';
      final controller = AnthorumEditingController(
        source: source,
        onSourceChanged: (_) {},
        onError: (_) {},
        onProtectedTap: (_) {},
        imageResolver: (path) async => _png,
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnthorumRichEditor(
              controller: controller,
              onInsert: () async {},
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

      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Collapse image'));
      await tester.pumpAndSettle();
      expect(FoldStore.instance!.isFolded('asset:/assets/x.png'), isTrue);
      expect(find.byKey(const ValueKey('image-folded')), findsOneWidget);
      expect(controller.document.toSource(), source);

      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Show image'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('image-folded')), findsNothing);
      expect(controller.document.toSource(), source);
    },
  );

  testWidgets('reading view: the fold button collapses an image', (
    tester,
  ) async {
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('fold-read-'),
    ))!;
    addTearDown(() => deleteTempDir(dir));
    FoldStore.instance = (await tester.runAsync(
      () => FoldStore.open(File('${dir.path}/fold_state.json')),
    ))!;
    final tall = (await tester.runAsync(_tallPng))!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnthorumReadView(
            source: '#image("/assets/x.png", width: 100%)\n\nПробежка',
            imageResolver: (_) async => tall,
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
    final full = tester.getSize(find.byType(Image)).height;
    await tester.tap(find.byTooltip('Collapse image'));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const ValueKey('image-folded'))).height,
      allOf(kImageFoldHeight, lessThan(full)),
    );
    await tester.tap(find.byTooltip('Show image'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('image-folded')), findsNothing);
  });
}
