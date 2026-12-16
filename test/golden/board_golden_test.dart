// W64.49: canvas goldens. Same rule as sheets_golden_test.dart: run only where
// GOLDENS=1 (macOS CI); the PNGs are made there with update_goldens.
@Tags(['golden'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/constants.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

final _skip = Platform.environment['GOLDENS'] == '1'
    ? false
    : 'goldens run on the macOS CI job (GOLDENS=1)';

const _heads = [
  'arrow',
  'open',
  'crow-one',
  'crow-many',
  'zero-one',
  'zero-many',
  'inherit',
  'compose',
  'aggregate',
];

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('board canvas, ${brightness.name}', skip: _skip != false, (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('board_golden'),
      ))!;
      addTearDown(() => deleteTempDir(dir));
      const person = NoteRef(
        id: 'p1',
        path: 'p1.typ',
        title: 'Ada Lovelace',
        kind: 'person',
        outgoingLinks: [],
      );
      final board = Board(
        id: 'g',
        title: 'Golden',
        layout: 'free',
        cards: [
          const BoardCard(
            id: 'rec',
            type: 'record',
            text: 'Person',
            x: 20,
            y: 20,
            w: 200,
            h: 128,
            extra: {
              'rows': ['id: int', 'name: text', 'born: date'],
              'sections': [1],
            },
          ),
          const BoardCard(
            id: 'per',
            type: 'person',
            ref: 'p1',
            x: 20,
            y: 200,
            w: 200,
            h: 80,
          ),
          for (var i = 0; i < _heads.length; i++) ...[
            BoardCard(
              id: 'a$i',
              type: 'text',
              text: 'A$i',
              x: 340,
              y: 20 + i * 90,
              w: 80,
              h: 50,
            ),
            BoardCard(
              id: 'b$i',
              type: 'text',
              text: 'B$i',
              x: 700,
              y: 20 + i * 90,
              w: 80,
              h: 50,
            ),
          ],
        ],
        edges: [
          for (var i = 0; i < _heads.length; i++)
            BoardEdge(
              id: 'e$i',
              from: 'a$i',
              to: 'b$i',
              label: _heads[i],
              extra: {
                'head': _heads[i],
                'style': const ['solid', 'dashed', 'dotted'][i % 3],
              },
            ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: anthorumTheme(brightness),
          home: Whiteboard(
            board: board,
            storage: LocalVaultStorage(dir),
            index: const VaultIndex(
              notesByPath: {'p1.typ': person},
              backlinksByTarget: {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/board_canvas_${brightness.name}.png'),
      );
    });
  }
}
