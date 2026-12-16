import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/rich_editor.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/review/review_store.dart';
import 'package:anthorum/widgets/ds/app_sheet.dart';
import 'package:anthorum/widgets/reading_mode.dart';
import 'package:anthorum/widgets/review_sheet.dart';
import 'package:anthorum_core/anthorum_core.dart';

import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

// Reading mode with review marks and the selection menu (RT.2, RT.6)
// against its FigCraft frame. With RENDER_DIR set the screens are also
// saved as PNGs:
//   RENDER_DIR=/tmp/render flutter test test/design/reading_review_frames_test.dart

const _source =
    '= Method\n\n'
    'The archive keeps every note as it was written. An anthology selects '
    'and orders notes for one reader.\n\n'
    'The supervisor reads the chapter and leaves comments beside it, never '
    'inside it.\n';

Annotation _mark(
  String id,
  AnnotationKind kind,
  String quote, {
  String? comment,
  String? tag,
  String? entity,
}) {
  final start = _plain.indexOf(quote);
  return annotationFromSelection(
    id: id,
    target: 'chapter-2',
    kind: kind,
    text: _plain,
    start: start,
    end: start + quote.length,
    author: 'Owner',
    created: '2026-12-15T10:00:00Z',
    comment: comment,
    tag: tag,
    entity: entity,
  );
}

const _plain =
    'Method\n'
    'The archive keeps every note as it was written. An anthology selects '
    'and orders notes for one reader.\n'
    'The supervisor reads the chapter and leaves comments beside it, never '
    'inside it.';

Map<String, Object?> _spec(Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/reading_review_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

Future<void> _loadFonts() async {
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
}

void main() {
  _reviewSheetTests();
  final renderDir = Platform.environment['RENDER_DIR'];
  final shot = GlobalKey();

  for (final brightness in Brightness.values) {
    testWidgets('reading review frame (${brightness.name})', (tester) async {
      if (renderDir != null) await tester.runAsync(_loadFonts);
      tester.view.physicalSize = const Size(360, 776);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        RepaintBoundary(
          key: shot,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: anthorumTheme(brightness),
            home: ReadingMode(
              source: _source,
              path: 'projects/thesis/chapter-2.typ',
              fontScale: 1,
              nightMode: false,
              onExit: () {},
              onPreferencesChanged: (_, _) async {},
              onProgress: (_, _) async {},
              annotations: [
                _mark(
                  'a-1',
                  AnnotationKind.comment,
                  'archive',
                  comment: 'Define it here',
                ),
                _mark(
                  'a-2',
                  AnnotationKind.highlight,
                  'every note as it was written',
                ),
                _mark(
                  'a-3',
                  AnnotationKind.entity,
                  'anthology',
                  entity: 'anthology',
                ),
                _mark('a-4', AnnotationKind.tag, 'supervisor', tag: 'review'),
              ],
              onReview: () {},
              reviewOpen: 4,
              selectionActions: [
                for (final label in ['Highlight', 'Comment', 'Tag', 'Entity'])
                  ReadSelectionAction(label, (_) {}),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final doc = find.textContaining('chapter', findRichText: true).first;
      final box = tester.getRect(doc);
      // Long-press "chapter" in the second paragraph.
      final painter = TextPainter(
        text: (tester.widget<RichText>(doc)).text,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: box.width);
      final at = painter.getOffsetForCaret(
        TextPosition(
          offset:
              (tester.widget<RichText>(
                doc,
              )).text.toPlainText().indexOf('chapter') +
              2,
        ),
        Rect.zero,
      );
      await tester.longPressAt(box.topLeft + at + const Offset(0, 8));
      await tester.pumpAndSettle();

      if (renderDir != null) {
        await tester.runAsync(() async {
          final boundary =
              shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          Directory(renderDir).createSync(recursive: true);
          File(
            '$renderDir/reading_review_${brightness.name}.png',
          ).writeAsBytesSync(data!.buffer.asUint8List());
        });
      }

      final digest = frameDigest(_spec(brightness));
      // The selection toolbar lives in the app's overlay, not in a route,
      // so its labels are read with the screen's own texts.
      final result = compareScreen(
        tester,
        FrameDigest(
          texts: [...digest.texts, ...digest.overlayTexts],
          icons: digest.icons,
          repeats: digest.repeats,
        ),
        brightness: brightness,
        knownDrift: _knownDrift(),
      );
      expect(result.ok, isTrue, reason: result.toString());
    });
  }
}

void _reviewSheetTests() {
  for (final brightness in Brightness.values) {
    testWidgets('review_sheet ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late BuildContext page;
      await tester.pumpWidget(
        MaterialApp(
          theme: anthorumTheme(brightness),
          home: Builder(
            builder: (context) {
              page = context;
              return const Scaffold();
            },
          ),
        ),
      );
      const professor = 'Prof. Lopes';
      final resolved = <String>[], tasks = <String>[];
      unawaited(
        showAppSheet<void>(
          page,
          builder: (_) => ReviewSheet(
            review: const DocumentReview(
              own: [
                Annotation(
                  id: 'a-3',
                  target: 'chapter-2',
                  kind: AnnotationKind.highlight,
                  quote: 'every note as it was written',
                ),
                Annotation(
                  id: 'a-4',
                  target: 'chapter-2',
                  kind: AnnotationKind.comment,
                  quote: 'supervisor',
                  comment: 'Ask about the cover page',
                  resolved: true,
                ),
              ],
              received: {
                'from-prof-lopes-thesis': [
                  Annotation(
                    id: 'a-1',
                    target: 'chapter-2',
                    kind: AnnotationKind.comment,
                    quote: 'the archive keeps everything',
                    comment: 'Which archive? Name it here',
                    author: professor,
                  ),
                  Annotation(
                    id: 'a-2',
                    target: 'chapter-2',
                    kind: AnnotationKind.tag,
                    quote: 'anthology',
                    tag: 'method',
                    author: professor,
                  ),
                ],
              },
            ),
            onResolve: (a, from, value) => resolved.add('${a.id} $from $value'),
            onMakeTask: (a) => tasks.add(reviewTaskText(a, 'Chapter 2')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final result = compareScreen(
        tester,
        frameDigest(
          (jsonDecode(
                    File(
                      'design/figcraft/specs/review_sheet_${brightness.name}.json',
                    ).readAsStringSync(),
                  )
                  as Map)
              .cast<String, Object?>(),
        ),
        brightness: brightness,
      );
      expect(result.ok, isTrue, reason: result.toString());
      // Resolve on a reviewer's row reports their folder.
      await tester.tap(find.byTooltip('Resolve').first);
      await tester.pumpAndSettle();
      expect(resolved, ['a-1 from-prof-lopes-thesis true']);
      // Make task on the next open row (a tag: no comment, so the quote).
      await tester.tap(find.byTooltip('Make task').first);
      expect(tasks, ['Review “anthology” (Chapter 2)']);
      expect(find.text('3 open · 1 resolved'), findsNothing);
      expect(find.text('2 open · 2 resolved'), findsOneWidget);
    });
  }
}

Set<String> _knownDrift() {
  final screens =
      jsonDecode(File('design/screens.json').readAsStringSync()) as Map;
  final frame = (screens['frames'] as Map)['reading_review'] as Map?;
  return {...?(frame?['knownDrift'] as List?)?.cast<String>()};
}
