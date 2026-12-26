import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/unified_board.dart';
import 'package:anthorum/widgets/whiteboard.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

NoteRef _note(String id, {List<String> partOf = const []}) => NoteRef(
  id: id,
  path: 'notes/$id.typ',
  title: id,
  outgoingLinks: const [],
  partOf: partOf,
);

void main() {
  testWidgets(
    'children become whiteboard cards in memory, no file is written (W67.A2-1)',
    (tester) async {
      final dir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('tree-seed'),
      );
      if (dir == null) throw StateError('No temp directory');
      addTearDown(() => deleteTempDir(dir));
      final vault = Vault(dir);
      final parent = _note('p');
      final notes = [
        parent,
        _note('c1', partOf: ['p']),
        _note('c2', partOf: ['p']),
      ];
      final index = VaultIndex(
        notesByPath: {for (final n in notes) n.path: n},
        backlinksByTarget: const {},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: UnifiedBoard(
            entity: parent,
            vault: vault,
            index: index,
            setStatus: (_, _) async {},
            mutateNote: (_, _) async => false,
            refreshIndex: () async => index,
          ),
        ),
      );
      Future<void> io() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();
      }

      for (
        var i = 0;
        i < 100 && find.byTooltip('Whiteboard').evaluate().isEmpty;
        i++
      ) {
        await io();
      }
      await tester.tap(find.byTooltip('Whiteboard'));
      for (
        var i = 0;
        i < 100 && find.byType(Whiteboard).evaluate().isEmpty;
        i++
      ) {
        await io();
      }
      final board = tester.widget<Whiteboard>(find.byType(Whiteboard)).board;
      expect(board.cards.length, 3);
      expect(board.edges.length, 2);
      for (var i = 0; i < 10; i++) {
        await io();
      }
      expect(File('${dir.path}/boards/p.board.json').existsSync(), isFalse);
    },
  );
}
