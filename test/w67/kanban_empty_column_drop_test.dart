import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/entity_board.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../support/temp_dir.dart';

const _entity = NoteRef(id: 'p', path: 'p.typ', title: 'P', outgoingLinks: []);

// Distance above the column bottom: well inside the body, below the header.
const _above = 150.0;
void main() {
  for (final phone in [false, true]) {
    testWidgets(
      'a card dropped in the lower body of an empty Done column is done'
      '${phone ? ' (phone, edge-scrolled)' : ''}',
      (tester) async {
        tester.view.physicalSize = phone
            ? const Size(392, 800)
            : const Size(1600, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final dir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('empty-drop'),
        );
        if (dir == null) throw StateError('No temp directory');
        addTearDown(() => deleteTempDir(dir));
        final vault = Vault(dir);
        await tester.runAsync(
          () => writeBoard(
            vault.storage,
            Board.fromJson({
              'id': 'board',
              'title': 'P',
              'scopeEntity': 'p',
              'columns': {
                'field': 'status',
                'values': ['todo', 'doing', 'done'],
              },
            }),
          ),
        );
        final index = VaultIndex(
          notesByPath: {'p.typ': _entity},
          backlinksByTarget: const {},
          tasks: const [TaskRef(id: 'a', notePath: 'p.typ', text: 'Alpha')],
        );
        final statuses = <String>[];
        await tester.pumpWidget(
          MaterialApp(
            home: EntityBoard(
              boardId: 'board',
              entity: _entity,
              vault: vault,
              index: index,
              setStatus: (task, status) async =>
                  statuses.add('${task.id}:$status'),
              mutateNote: (path, change) async => true,
              refreshIndex: () async => index,
            ),
          ),
        );
        for (var i = 0; i < 60 && find.text('Alpha').evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 80)),
          );
          await tester.pump();
        }
        final done = find.byKey(const ValueKey('board-column-done'));
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('Alpha')),
        );
        await tester.pump(const Duration(milliseconds: 600));
        if (phone) {
          // Hold at the right edge until the Done column scrolls into view.
          await gesture.moveTo(const Offset(385, 300));
          for (var i = 0; i < 60; i++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
        }
        final box = tester.getRect(done);
        await gesture.moveTo(
          Offset(
            phone ? box.center.dx.clamp(10, 300) : box.center.dx,
            box.bottom - _above,
          ),
        );
        await tester.pump();
        await gesture.up();
        for (var i = 0; i < 30; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 80)),
          );
          await tester.pump();
        }
        expect(statuses, ['a:done']);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
