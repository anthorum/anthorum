// frame: diagram_flowchart
// frame: diagram_journey
// frame: diagram_class
// frame: diagram_sequence
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../../packages/anthorum_core/test/support/diagram_samples.dart';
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

/// Each frame: its Mermaid sample, the board title, and texts the canvas
/// paints or the frame draws as overlay that the text comparison skips.
final _frames = {
  'diagram_flowchart': (
    flowchartSamples['flow_login']!,
    'Login flow',
    const {'Yes', 'No'},
  ),
  'diagram_journey': (
    journeySamples['journey_day']!,
    'My working day',
    const {'Go to work', 'Go home'},
  ),
  'diagram_class': (
    umlSamples['class_study']!,
    'The study',
    const {'Study', '1 attends 1..*'},
  ),
  'diagram_sequence': (
    umlSamples['sequence_sync']!,
    'How a note is saved',
    const {
      'alt nobody else changed it',
      'loop every minute',
      '1. Edit note',
      '2. Save locally',
      '3. Upload (ETag 41)',
      '4. 201 stored',
      'changed on the Mac',
      '5. 412 conflict',
      '6. Get the other copy',
      '7. Text of the Mac',
      '8. Anything new?',
      '9. ETag 42',
      '10. Show the note',
    },
  ),
};

void main() {
  for (final MapEntry(key: frame, value: (source, title, drift))
      in _frames.entries) {
    for (final brightness in Brightness.values) {
      testWidgets('$frame ${brightness.name} frame', (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final dir = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('diagram_frame'),
        ))!;
        addTearDown(() => deleteTempDir(dir));
        final board = mermaidTextBoard(source, id: 'mermaid-1', title: title);
        await tester.pumpWidget(
          MaterialApp(
            theme: anthorumTheme(brightness),
            home: Whiteboard(
              board: board,
              storage: LocalVaultStorage(dir),
              index: const VaultIndex(notesByPath: {}, backlinksByTarget: {}),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        final spec = _spec(frame, brightness);
        final result = compareScreen(
          tester,
          frameDigest({...spec, 'overlay': const []}),
          brightness: brightness,
          // Edge labels are painted on the canvas, not text widgets.
          knownDrift: drift,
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
        // A point only carries the ends of lines; nothing is drawn there.
        expect(
          frameCards,
          hasLength(board.cards.where((c) => c.type != 'point').length),
        );
        final screen = {
          for (final name in frameCards.keys)
            name: tester.getTopLeft(
              find.textContaining(RegExp('^${RegExp.escape(name)}(\n|\$)')),
            ),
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
}
