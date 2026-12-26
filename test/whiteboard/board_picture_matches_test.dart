import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum/widgets/whiteboard_export.dart';
import 'package:anthorum/widgets/whiteboard_paint.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/temp_dir.dart';

const _index = VaultIndex(
  notesByPath: {
    'notes/plan.typ': NoteRef(
      id: 'plan',
      path: 'notes/plan.typ',
      title: 'Garden plan',
      outgoingLinks: [],
      contentHash: 'h',
    ),
    'people/ada.typ': NoteRef(
      id: 'ada',
      path: 'people/ada.typ',
      title: 'Ada Marsh',
      kind: 'person',
      outgoingLinks: [],
      contentHash: 'h',
    ),
  },
  backlinksByTarget: {},
  tasks: [
    TaskRef(
      id: 'water',
      notePath: 'notes/plan.typ',
      text: 'Water the beds',
      status: 'doing',
    ),
  ],
);

BoardCard _card(
  String id,
  String type,
  num x,
  num y, {
  String? ref,
  String? text,
  String? color,
  num w = 200,
  num h = 100,
  Map<String, Object?> extra = const {},
}) => BoardCard(
  id: id,
  type: type,
  ref: ref,
  text: text,
  color: color,
  x: x,
  y: y,
  w: w,
  h: h,
  extra: extra,
);

final _board = Board(
  id: 'all',
  title: 'All cards',
  layout: 'free',
  cards: [
    _card('text', 'text', 0, 0, text: 'Two words\nand a line'),
    _card('tint', 'text', 220, 0, text: 'Blue', color: '#1565c0'),
    _card(
      'swatch',
      'text',
      440,
      0,
      text: 'Dark',
      color: '#102030',
      extra: {'swatch': true},
    ),
    _card('plain', 'text', 660, 0, text: 'No box', extra: {'plain': true}),
    _card('note', 'note', 0, 120, ref: 'plan'),
    _card('task', 'task', 220, 120, ref: 'water'),
    _card('url', 'url', 440, 120, ref: 'https://example.org/a'),
    _card('gone', 'note', 660, 120, ref: 'nobody'),
    _card('person', 'person', 0, 240, ref: 'ada'),
    _card(
      'family',
      'person',
      220,
      240,
      ref: 'ada',
      extra: {
        'sex': 'female',
        'lines': ['born Reed', '1901 to 1980'],
        'adopted': true,
        'focus': true,
      },
    ),
    _card(
      'record',
      'record',
      440,
      240,
      text: 'Plant',
      extra: {
        'rows': ['id', 'name', 'bed'],
        'sections': [1],
      },
    ),
    _card(
      'faded',
      'person',
      660,
      240,
      ref: 'ada',
      extra: {
        'faded': true,
        'lines': ['1950'],
      },
    ),
    for (final (i, shape) in const [
      'rect',
      'ellipse',
      'triangle',
      'diamond',
    ].indexed)
      _card(
        shape,
        'text',
        220 * i,
        360,
        text: 'Go',
        h: 120,
        extra: {'shape': shape, if (i == 1) 'strokeWidth': 4},
      ),
    for (final (i, shape) in const ['diamond', 'stadium', 'round'].indexed)
      _card(
        'flow-$shape',
        'note',
        220 * i,
        500,
        text: 'Ask',
        extra: {'shape': shape},
      ),
  ],
  viewport: const BoardViewport(x: 20, y: 20, zoom: 1),
);

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('the picture of a board shows each card as the board does, '
        '${brightness.name}', (tester) async {
      debugDisableShadows = false;
      addTearDown(() => debugDisableShadows = true);
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('board-picture'),
      ))!;
      addTearDown(() => deleteTempDir(dir));
      final storage = LocalVaultStorage(dir);
      await tester.runAsync(() async {
        await storage.writeText(
          'notes/plan.typ',
          '= Garden plan\nBeds first\n',
        );
        await storage.writeText('people/ada.typ', 'A botanist\n');
      });
      await tester.pumpWidget(
        RepaintBoundary(
          child: MaterialApp(
            theme: anthorumTheme(brightness),
            home: Whiteboard(
              board: _board,
              storage: storage,
              index: _index,
              embedded: true,
            ),
          ),
        ),
      );
      for (
        var i = 0;
        i < 100 &&
            (find.text('Beds first').evaluate().isEmpty ||
                find.text('A botanist').evaluate().isEmpty);
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      final look = BoardLook.of(
        tester.element(find.byKey(const ValueKey('board-card-text'))),
        _board,
      );
      final at = {
        for (final card in _board.cards)
          card.id: tester.getTopLeft(
            find.byKey(ValueKey('board-card-${card.id}')),
          ),
      };
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byType(RepaintBoundary).first,
      );
      final wrong = <String, String>{};
      await tester.runAsync(() async {
        Future<(Uint8List, int)> pixels(ui.Image image) async =>
            ((await image.toByteData())!.buffer.asUint8List(), image.width);
        final screen = await pixels(await boundary.toImage(pixelRatio: 2));
        final png = await boardPngBytes(
          _board,
          look,
          titleOf: (_) => 'not the words of the board',
          index: _index,
          previewOf: (note) async => boardNotePreviewOf(storage, note),
        );
        if (Platform.environment['BOARD_PICTURE_DIR'] case final out?) {
          final shot = await boundary.toImage(pixelRatio: 2);
          final data = await shot.toByteData(format: ui.ImageByteFormat.png);
          File(
            '$out/screen-${brightness.name}.png',
          ).writeAsBytesSync(data!.buffer.asUint8List());
          File('$out/picture-${brightness.name}.png').writeAsBytesSync(png!);
        }
        final codec = await ui.instantiateImageCodec(png!);
        final picture = await pixels((await codec.getNextFrame()).image);
        for (final card in _board.cards) {
          var off = 0, all = 0;
          for (var y = 0; y < card.h * 2; y++) {
            for (var x = 0; x < card.w * 2; x++) {
              // The resize handle is only on the board.
              if (x > card.w * 2 - 48 && y > card.h * 2 - 48) continue;
              int channel((Uint8List, int) image, num left, num top, int c) =>
                  image.$1[((top * 2).round() + y) * image.$2 * 4 +
                      ((left * 2).round() + x) * 4 +
                      c];
              all++;
              for (var c = 0; c < 3; c++) {
                final a = channel(screen, at[card.id]!.dx, at[card.id]!.dy, c);
                final b = channel(picture, card.x + 24, card.y + 24, c);
                if ((a - b).abs() > 24) {
                  off++;
                  break;
                }
              }
            }
          }
          if (off / all > 0.002) {
            wrong[card.id] = '${(100 * off / all).toStringAsFixed(1)} %';
          }
        }
      });
      expect(wrong, isEmpty, reason: 'share of pixels that differ');
    });
  }
}

Future<String> boardNotePreviewOf(VaultStorage storage, NoteRef note) async =>
    note.id == 'plan' ? 'Beds first' : 'A botanist';
