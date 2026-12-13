// frame: diagram_flowchart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tylog/widgets/constants.dart';
import 'package:tylog/widgets/whiteboard.dart';
import 'package:tylog_core/tylog_core.dart';

import '../../packages/tylog_core/test/diagram_samples.dart';
import '../support/temp_dir.dart';
import 'support/frame_digest.dart';
import 'support/screen_compare.dart';

Map<String, Object?> _spec(String frame, Brightness brightness) =>
    (jsonDecode(
              File(
                'design/figcraft/specs/${frame}_${brightness.name}.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, Object?>();

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('diagram_flowchart ${brightness.name} frame', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('diagram_frame'),
      ))!;
      addTearDown(() => deleteTempDir(dir));
      final board = mermaidBoard(
        parseMermaid(flowchartSamples['flow_login']!),
        id: 'mermaid-1',
        title: 'Login flow',
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: tyLogTheme(brightness),
          home: Whiteboard(
            board: board,
            storage: LocalVaultStorage(dir),
            index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      final spec = _spec('diagram_flowchart', brightness);
      final result = compareScreen(
        tester,
        frameDigest({...spec, 'overlay': const []}),
        brightness: brightness,
        // Edge labels are painted on the canvas, not text widgets.
        knownDrift: const {'Yes', 'No'},
      );
      expect(result.ok, isTrue, reason: result.toString());

      // The frame's cards (overlay layers) sit where the board draws them:
      // same rows top to bottom and same left/right order within a row.
      final frameCards = <String, (num, num)>{
        for (final o in (spec['overlay'] as List).cast<Map>())
          if ((o['node'] as Map)['name'] case final String name
              when name.startsWith('Card '))
            name.substring(5): (o['x'] as num, o['y'] as num),
      };
      expect(frameCards, hasLength(board.cards.length));
      final screen = {
        for (final name in frameCards.keys)
          name: tester.getTopLeft(find.text(name)),
      };
      final names = frameCards.keys.toList();
      for (final a in names) {
        for (final b in names) {
          final (fx1, fy1) = frameCards[a]!;
          final (fx2, fy2) = frameCards[b]!;
          final sa = screen[a]!, sb = screen[b]!;
          if ((fy1 - fy2).abs() > 8) {
            expect(sa.dy < sb.dy, fy1 < fy2, reason: '$a / $b rows');
          } else if ((fx1 - fx2).abs() > 8) {
            expect(sa.dx < sb.dx, fx1 < fx2, reason: '$a / $b order');
          }
        }
      }
    });
  }
}
