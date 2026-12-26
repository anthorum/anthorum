// frame: year_recap
//
// More > Your year with a made-up year. With RENDER_DIR set it also saves PNGs.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/year_recap_page.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/year_recap.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

void main() {
  final renderDir = Platform.environment['RENDER_DIR'];
  final shot = GlobalKey();

  setUpAll(() async {
    if (renderDir == null) return;
    final cache =
        '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
    Future<ByteData> bytes(String name) async =>
        ByteData.sublistView(File('$cache/$name').readAsBytesSync());
    await (FontLoader('Roboto')
          ..addFont(bytes('Roboto-Regular.ttf'))
          ..addFont(bytes('Roboto-Medium.ttf')))
        .load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(bytes('MaterialIcons-Regular.otf'))).load();
  });

  for (final brightness in Brightness.values) {
    testWidgets('year_recap ${brightness.name} frame', (tester) async {
      // Tall enough for the whole page.
      tester.view.physicalSize = const Size(360, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Uint8List? picture;
      await tester.pumpWidget(
        RepaintBoundary(
          key: shot,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: anthorumTheme(brightness),
            home: YearRecapPage(
              year: 2026,
              today: DateTime(2026, 12, 24),
              count: (_) async => demoYear(),
              share: (png, name, _) async {
                picture = png;
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (renderDir != null) {
        await tester.runAsync(() async {
          final box =
              shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await box.toImage(pixelRatio: 2);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            '$renderDir/year_recap_${brightness.name}.png',
          ).writeAsBytesSync(data!.buffer.asUint8List());
          await tester.tap(find.text('Share this picture'));
          while (picture == null) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          File(
            '$renderDir/year_recap_picture_${brightness.name}.png',
          ).writeAsBytesSync(picture!);
        });
        await tester.pumpAndSettle();
      }
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/year_recap_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      // The screen gives two cards in a row as both numbers, then both names,
      // so those rows are compared without their order. The picture repeats
      // numbers of the cards; its small ones are in year_recap_page_test.dart.
      final cards = ((spec['body']! as List).single as Map)['c'] as List;
      bool isRow(Object? node) => node is Map && node['t'] == 'row';
      final rows = cards.where(isRow).toList();
      final column = [
        for (final card in cards.cast<Map>())
          if (!isRow(card))
            card['c'] is List
                ? {
                    ...card,
                    'c': [
                      for (final node in card['c'] as List)
                        if (!isRow(node)) node,
                    ],
                  }
                : card,
      ];
      expect(rows, hasLength(3));
      final rowTexts = frameDigest({'body': rows}).texts;
      for (final (body, unordered) in [
        (column, const <String>{}),
        (rows, {for (final t in rowTexts) t.text}),
      ]) {
        final result = compareScreen(
          tester,
          frameDigest({
            ...spec,
            'top': body == column ? spec['top'] : [],
            'body': body,
          }),
          brightness: brightness,
          unordered: unordered,
        );
        expect(result.ok, isTrue, reason: '$result');
      }
    });
  }
}
