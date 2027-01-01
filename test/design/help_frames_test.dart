// frame: help_page
// frame: search_actions
//
// Help, and what Search finds the app can do (NU.13). With RENDER_DIR set it
// also saves PNGs with real fonts.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:anthorum/knowledge_screen.dart';
import 'package:anthorum/widgets/help_page.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/ds/ds.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/material_fonts.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

final _renderDir = Platform.environment['RENDER_DIR'];

Future<void> _check(
  WidgetTester tester,
  String frame,
  Brightness mode,
  Widget screen,
) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  if (_renderDir != null) await tester.runAsync(loadMaterialFonts);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: anthorumTheme(mode),
        home: screen,
      ),
    ),
  );
  await tester.pumpAndSettle(const Duration(seconds: 1));
  if (_renderDir != null) {
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final png = await boundary.toImageSync().toByteData(
        format: ui.ImageByteFormat.png,
      );
      File(
        '$_renderDir/$frame-${mode.name}.png',
      ).writeAsBytesSync(png!.buffer.asUint8List());
    });
  }
  final spec =
      (jsonDecode(
                File(
                  'design/figcraft/specs/${frame}_${mode.name}.json',
                ).readAsStringSync(),
              )
              as Map)
          .cast<String, Object?>();
  final result = compareScreen(tester, frameDigest(spec), brightness: mode);
  expect(result.ok, isTrue, reason: '$frame ${mode.name}: $result');
}

void main() {
  testWidgets('one letter does not search yet', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: HelpPage()));
    final search = find.byKey(const ValueKey('help-search'));
    await tester.scrollUntilVisible(
      search,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(search, 'c');
    await tester.pumpAndSettle();
    expect(find.text('Nothing here has that name'), findsNothing);
    await tester.enterText(search, 'qq');
    await tester.pumpAndSettle();
    expect(find.text('Nothing here has that name'), findsOneWidget);
  });

  for (final mode in Brightness.values) {
    testWidgets('help_page ${mode.name} frame', (tester) async {
      await _check(tester, 'help_page', mode, const HelpPage());
    });

    testWidgets('search_actions ${mode.name} frame', (tester) async {
      await _check(
        tester,
        'search_actions',
        mode,
        KnowledgeScreen(
          index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          search: (_, _, _) async => [
            PkmsSearchResult(
              id: 'mum',
              path: 'notes/mum.typ',
              title: 'Things to share with Mum',
              kind: 'note',
              tags: const [],
              score: 0,
            ),
          ],
          problems: const [],
          onOpenNote: (_) {},
          onFind: (_) {},
          initialQuery: 'share',
        ),
      );
    });
  }
}
