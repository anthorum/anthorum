// frame: whiteboard_find
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/widgets/constants.dart';
import 'dart:ui' as ui;

import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum/widgets/whiteboard_export.dart';
import 'package:anthorum/widgets/whiteboard_find.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'design/support/frame_digest.dart';
import 'design/support/screen_compare.dart';
import 'support/temp_dir.dart';

void main() {
  test('finds card text and note titles without regard to case', () {
    const board = Board(
      id: 'board',
      title: 'Board',
      layout: 'free',
      cards: [
        BoardCard(id: 'text', type: 'text', text: 'A blue card'),
        BoardCard(id: 'note', type: 'note'),
      ],
    );
    String title(String id) => id == 'note' ? 'Blue note' : '';
    expect(findCards(board, 'BLUE', title), containsAll(['text', 'note']));
    expect(findCards(board, 'note', title), ['note']);
    expect(findCards(board, '  ', title), isEmpty);
    expect(findCards(board, 'missing', title), isEmpty);
  });

  late Directory dir;
  late LocalVaultStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wb-find');
    storage = LocalVaultStorage(dir);
  });
  tearDown(() => deleteTempDir(dir));

  const board = Board(
    id: 'find',
    title: 'Board',
    layout: 'free',
    cards: [
      BoardCard(
        id: 'match',
        type: 'text',
        text: 'Needle',
        x: 30,
        y: 30,
        w: 200,
        h: 100,
      ),
    ],
  );

  testWidgets('find selects the matching card', (tester) async {
    tester.view.physicalSize = const Size(1100, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Whiteboard(board: board, storage: storage, index: null),
      ),
    );
    await tester.tap(find.byTooltip('Find and share'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find on board'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('board-find-field')), 'needle');
    await tester.pump();
    expect(find.text('1 of 1'), findsOneWidget);
    expect(find.byTooltip('Open selected card'), findsOneWidget);
  });

  testWidgets('PNG has the expected dimensions', (tester) async {
    late BoardLook look;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            look = BoardLook.of(context, board);
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.runAsync(() async {
      final bytes = await boardPngBytes(board, look, titleOf: (_) => 'Needle');
      final codec = await ui.instantiateImageCodec(bytes!);
      final image = (await codec.getNextFrame()).image;
      expect(image.width, 496);
      expect(image.height, 296);
      image.dispose();
      codec.dispose();
    });
  });

  for (final source in [
    '#link("board:find")[Board]',
    'Other words #link("board:find")[Board]',
  ]) {
    testWidgets('board link preview: $source', (tester) async {
      final controller = AnthorumEditingController(
        source: source,
        onSourceChanged: (_) {},
        onError: (error) => fail('$error'),
        onProtectedTap: (_) {},
        imageResolver: (_) async => Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'id': 'find',
              'title': 'Board',
              'layout': 'free',
              'cards': [
                {
                  'id': 'one',
                  'type': 'text',
                  'text': 'First',
                  'x': 0,
                  'y': 0,
                  'w': 100,
                  'h': 100,
                },
                {
                  'id': 'two',
                  'type': 'text',
                  'text': 'Second',
                  'x': 120,
                  'y': 0,
                  'w': 100,
                  'h': 100,
                },
              ],
            }),
          ),
        ),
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
      expect(
        find.byType(BoardPreview),
        source.startsWith('Other') ? findsNothing : findsOneWidget,
      );
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('whiteboard_find ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Whiteboard(board: board, storage: storage, index: null),
        ),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Find on board'));
      await tester.pumpAndSettle();
      final spec =
          (jsonDecode(
                    File(
                      'design/figcraft/specs/whiteboard_find_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>();
      final digest = frameDigest(spec);
      // The find bar is drawn over the board, but is not a modal overlay.
      final result = compareScreen(
        tester,
        FrameDigest(
          texts: [...digest.texts, ...digest.overlayTexts],
          icons: digest.icons,
          repeats: digest.repeats,
        ),
        brightness: brightness,
        unordered: {for (final text in digest.overlayTexts) text.text},
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}
